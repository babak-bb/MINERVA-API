"""Export the contents of a MINERVA disease map to Excel or CSV files.

A MINERVA server hosts projects, a project holds one or more maps, and each map
contains elements (proteins, genes, drugs, ...) and the reactions between them.
This script reads them through the MINERVA REST API and writes one table per map.

    python minerva_export.py                         # COVID-19 Disease Map
    python minerva_export.py --server URL --reactions

Run with --help for all options, and see MINERVA_API_Guide.md for the API itself.
"""

import argparse
import json
import os
import re
import sys
import time
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import pandas as pd
import requests
from openpyxl.cell.cell import ILLEGAL_CHARACTERS_RE
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry

DEFAULT_SERVER = "https://covid19map.elixir-luxembourg.org/minerva/"
ELEMENT_COLUMNS = ["id", "name", "type", "references"]
REACTION_COLUMNS = ["id", "reactionId", "type", "reactants", "modifiers", "products", "references"]
MAX_FAILURES_IN_A_ROW = 3


class MinervaClient:
    """A small read-only client for the MINERVA REST API (the /minerva/api/ paths)."""

    def __init__(self, server, token=None):
        self.root = server_root(server)
        self.session = requests.Session()
        # Temporary failures are retried after 0, 2, 4 and 8 seconds, then reported.
        retry = Retry(total=4, backoff_factor=1, status_forcelist=[429, 500, 502, 503, 504])
        self.session.mount("https://", HTTPAdapter(max_retries=retry))
        self.session.mount("http://", HTTPAdapter(max_retries=retry))
        if token:
            host = urlparse(self.root).hostname
            # Python's cookie handling expects ".local" on names without a dot, such as localhost.
            domain = host if "." in host else host + ".local"
            self.session.cookies.set("MINERVA_AUTH_TOKEN", token, domain=domain)

    def get(self, path, **params):
        """Return the decoded JSON answer of GET <server>/api/<path>."""
        response = self.session.get(f"{self.root}/api/{path}", params=params, timeout=(10, 120))
        response.raise_for_status()
        try:
            return response.json()
        except requests.JSONDecodeError as error:
            raise requests.RequestException(
                f"{response.url} did not return JSON. Is this a MINERVA server?"
            ) from error

    def default_project(self):
        """Return the id of the project that the server opens by default, or None."""
        for option in self.get("configuration/")["options"]:
            if option["type"] == "DEFAULT_MAP":
                return option.get("value")
        return None

    def projects(self):
        return self.get("projects/")

    def maps(self, project):
        return self.get(f"projects/{project}/models/")

    def elements(self, project, map_id, columns):
        return self.get(
            f"projects/{project}/models/{map_id}/bioEntities/elements/", columns=",".join(columns)
        )

    def reactions(self, project, map_id, columns):
        return self.get(
            f"projects/{project}/models/{map_id}/bioEntities/reactions/", columns=",".join(columns)
        )


def server_root(url):
    """Reduce any address copied from a MINERVA page to https://host/minerva."""
    if "://" not in url:
        url = "https://" + url
    match = re.match(r"https?://[^?#]*?/minerva(?=[/?#]|$)", url)
    return match.group() if match else re.split(r"[?#]", url)[0].rstrip("/") + "/minerva"


def project_in_url(url):
    """Return the project id from an address such as .../minerva/?id=my_project, or None."""
    return parse_qs(urlparse(url).query).get("id", [None])[0]


def format_references(references):
    """Turn a list of annotations into text such as 'HGNC_SYMBOL:SNCA; UNIPROT:P37840'."""
    return "; ".join(f"{ref['type']}:{ref['resource']}" for ref in references or [])


def format_value(column, value):
    """Turn one API value into something that fits in a single table cell."""
    if column == "references":
        value = format_references(value)
    elif isinstance(value, list) and not any(isinstance(item, (dict, list)) for item in value):
        value = "; ".join(str(item) for item in value)
    elif isinstance(value, (dict, list)):
        value = json.dumps(value, ensure_ascii=False)
    # Excel files cannot hold control characters, which do turn up in map notes.
    return ILLEGAL_CHARACTERS_RE.sub("", value) if isinstance(value, str) else value


def element_rows(elements, columns):
    return [{col: format_value(col, el.get(col)) for col in columns} for el in elements]


def reaction_rows(reactions, names):
    """Describe each reaction by the names of its participants.

    names maps an element id to its name. A modifier is followed by its role, for
    example 'ACE2 (Catalysis)'. The ids are kept too, because names are not unique.
    An element with a blank name, such as a degradation symbol, appears as '[id]'.
    """
    def label(element_id):
        return (names.get(element_id) or "").strip() or f"[{element_id}]"

    rows = []
    for reaction in reactions:
        row = {col: reaction.get(col) for col in ("id", "reactionId", "type")}
        for side in ("reactants", "modifiers", "products"):
            participants = reaction.get(side) or []
            labels = [label(p["aliasId"]) for p in participants]
            if side == "modifiers":
                labels = [f"{text} ({p['type']})" for text, p in zip(labels, participants)]
            row[side] = format_value(side, labels)
            row[f"{side}_ids"] = format_value(side, [p["aliasId"] for p in participants])
        row["references"] = format_value("references", reaction.get("references"))
        rows.append(row)
    return rows


def write_table(rows, columns, path):
    table = pd.DataFrame(rows, columns=columns)
    if path.suffix == ".csv":
        # The byte order mark makes Excel read accents and Greek letters correctly.
        table.to_csv(path, index=False, encoding="utf-8-sig")
    else:
        table.to_excel(path, index=False)


def export_map(client, project, map_id, columns, with_reactions, out, extension):
    """Write the table(s) of one map and return its number of elements and reactions."""
    # id and name are always requested, because the reaction table needs them.
    wanted = list(dict.fromkeys(["id", "name", *columns]))
    elements = client.elements(project, map_id, wanted)
    write_table(element_rows(elements, columns), columns, out / f"module_{map_id}.{extension}")
    if not with_reactions:
        return len(elements), None

    reactions = client.reactions(project, map_id, REACTION_COLUMNS)
    rows = reaction_rows(reactions, {el["id"]: el["name"] for el in elements})
    header = ["id", "reactionId", "type", "reactants", "modifiers", "products"]
    header += ["reactants_ids", "modifiers_ids", "products_ids", "references"]
    write_table(rows, header, out / f"reactions_{map_id}.{extension}")
    return len(elements), len(reactions)


def id_list(text):
    return [int(part) for part in text.split(",")]


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description="Export the elements and reactions of a MINERVA disease map.",
        epilog="For a map that needs a login, put an access token in the MINERVA_TOKEN "
        "environment variable.",
    )
    parser.add_argument("--server", default=DEFAULT_SERVER,
                        help="address of the MINERVA server (default: %(default)s)")
    parser.add_argument("--project", help="project id (default: the server's default project)")
    parser.add_argument("--list-projects", action="store_true",
                        help="list the projects you can read, then stop")
    parser.add_argument("--map-id", type=id_list, metavar="ID[,ID...]",
                        help="export only these maps (default: all maps)")
    parser.add_argument("--columns", default=",".join(ELEMENT_COLUMNS),
                        help="element fields to export (default: %(default)s)")
    parser.add_argument("--reactions", action="store_true", help="also export the reactions")
    parser.add_argument("--format", choices=["xlsx", "csv"], default="xlsx")
    parser.add_argument("--out", type=Path, default=Path("output"),
                        help="folder for the files (default: %(default)s)")
    parser.add_argument("--delay", type=float, default=2,
                        help="seconds to wait between maps (default: %(default)s)")
    return parser.parse_args(argv)


def run(args):
    client = MinervaClient(args.server, token=os.environ.get("MINERVA_TOKEN"))

    if args.list_projects:
        for project in client.projects():
            print(f"{project['projectId']}\t{project.get('name') or ''}")
        return 0

    project = args.project or project_in_url(args.server) or client.default_project()
    if not project:
        print("This server has no default project. Choose one with --project; "
              "--list-projects shows them.", file=sys.stderr)
        return 1

    maps = client.maps(project)
    if args.map_id:
        unknown = set(args.map_id) - {m["idObject"] for m in maps}
        if unknown:
            print(f"Not in project {project}: map {sorted(unknown)}", file=sys.stderr)
            return 1
        maps = [m for m in maps if m["idObject"] in args.map_id]

    columns = [col.strip() for col in args.columns.split(",") if col.strip()]
    args.out.mkdir(parents=True, exist_ok=True)
    print(f"Project {project} on {client.root}: {len(maps)} map(s)")

    summary, failed, failures_in_a_row = [], [], 0
    for number, model in enumerate(maps, start=1):
        if failures_in_a_row == MAX_FAILURES_IN_A_ROW:
            print("Stopping: the server is down or is refusing requests. Try again later.")
            failed += [m["idObject"] for m in maps[number - 1:]]
            break
        if number > 1:
            time.sleep(args.delay)
        map_id, name = model["idObject"], model["name"]
        print(f"[{number}/{len(maps)}] {name} (id {map_id}) ... ", end="", flush=True)
        try:
            n_elements, n_reactions = export_map(
                client, project, map_id, columns, args.reactions, args.out, args.format
            )
        except requests.RequestException as error:
            print(f"failed: {error}")
            failed.append(map_id)
            failures_in_a_row += 1
            continue
        failures_in_a_row = 0
        counts = f"{n_elements} elements"
        if args.reactions:
            counts += f", {n_reactions} reactions"
        print(counts)
        summary.append({"map_id": map_id, "name": name,
                        "elements": n_elements, "reactions": n_reactions})

    header = ["map_id", "name", "elements"] + (["reactions"] if args.reactions else [])
    write_table(summary, header, args.out / f"maps.{args.format}")
    print(f"Files are in {args.out.resolve()}")
    if failed:
        retry = ",".join(str(map_id) for map_id in failed)
        print(f"{len(failed)} map(s) not exported. To try them again, add: --map-id {retry}",
              file=sys.stderr)
        return 1
    return 0


def main(argv=None):
    try:
        return run(parse_args(argv))
    except requests.RequestException as error:
        print(f"The MINERVA server did not answer as expected: {error}", file=sys.stderr)
        if error.response is not None and error.response.status_code in (401, 403):
            print("This content needs a login. Put a valid access token in MINERVA_TOKEN.",
                  file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
