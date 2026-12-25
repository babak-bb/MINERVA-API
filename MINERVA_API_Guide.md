# A short guide to the MINERVA API

This guide shows how to read a disease map from a program instead of the browser. It covers what most people need first, and links to the official documentation for the rest.

- [What the API is for](#what-the-api-is-for)
- [Two APIs: which one to use](#two-apis-which-one-to-use)
- [How a map is organised](#how-a-map-is-organised)
- [Your first requests](#your-first-requests)
- [Common tasks](#common-tasks)
- [The same in R](#the-same-in-r)
- [Element fields](#element-fields)
- [Logging in](#logging-in)
- [Using the new API](#using-the-new-api)
- [When something goes wrong](#when-something-goes-wrong)
- [Good habits](#good-habits)
- [Further reading](#further-reading)

## What the API is for

MINERVA is a web platform for viewing and managing disease maps. Its REST API gives programs access to the same content. You send a web address, and the server answers with data, usually in JSON format.

Typical uses are:

- listing all proteins, genes or drugs in a map, with their database identifiers
- getting the reactions, to build a network for Cytoscape, R or Python
- searching for a gene across all the maps in a project
- finding drugs that target something in the map
- downloading a map as an image or a CellDesigner, SBML, SBGN-ML or GPML file
- converting a file between those formats

An API is not the same as a plugin. A plugin is JavaScript that runs inside the MINERVA page and adds something to it. The API works from outside, in any language, with no browser open.

## Two APIs: which one to use

| | Legacy API | New API |
| --- | --- | --- |
| Address | `https://<server>/minerva/api/` | `https://<server>/minerva/new_api/` |
| Status | Still available in MINERVA 22, which shows a message asking users of the old API to move to the new one | The recommended API from MINERVA 22. The documentation for version 21 still called it unstable. |
| Login | Session cookie | Bearer token |
| Lists | All results at once | Pages of 20 results by default |
| Documentation | [22.0 legacy](https://minerva.pages.uni.lu/api/22.0/index.html) | [22.0 new](https://minerva.pages.uni.lu/api/22.0/new_api.html) |

Servers are upgraded at different times, so check the version first (see [Your first requests](#your-first-requests)). On a server older than 22, use the legacy API. On version 22 or later, both work, but the new API is the better choice for code you want to keep.

The examples below use the legacy API, because it works on both older and current servers. The export tool in this repository uses it for the same reason. [Using the new API](#using-the-new-api) shows what changes.

## How a map is organised

```
server                 https://covid19map.elixir-luxembourg.org/minerva/
└── project            one disease map, for example an edition of the COVID-19 Disease Map
    └── map            a diagram: the main map or one of its submaps
        ├── element    protein, gene, RNA, drug, complex, compartment, phenotype ...
        └── reaction   connects elements: reactants, modifiers, products
```

Some names are easy to mix up:

| Name | Meaning |
| --- | --- |
| `projectId` | The short text name of a project. In the browser, it is the `id` in `.../minerva/?id=my_project`. |
| `model` | The legacy API's word for a map. The new API says `map`. |
| `idObject` | The number of a map, in the legacy API's list of maps. |
| `id` | The number of an element or reaction in the MINERVA database. |
| `elementId`, `reactionId` | The identifier from the source file, such as `sa12` or `re5`. |
| `aliasId` | In a reaction, the `id` of a participating element. |
| `references` | Annotations: links to databases such as HGNC, UniProt, ChEBI or PubMed. |

The same protein can appear several times in a map. Each copy is a separate element with its own `id`.

## Your first requests

Public maps need no login. You can open these addresses in a browser, or use `curl`:

```bash
SERVER=https://covid19map.elixir-luxembourg.org/minerva

# The server's version, its default project, and other settings
curl "$SERVER/api/configuration/"

# The projects you can read
curl "$SERVER/api/projects/"
```

In the configuration, `version` is the MINERVA version. The default project is the option whose `type` is `DEFAULT_MAP`.

The same thing in Python, continuing as far as the elements of one map:

```python
import requests

server = "https://covid19map.elixir-luxembourg.org/minerva"

def get(path, **params):
    response = requests.get(f"{server}/api/{path}", params=params, timeout=60)
    response.raise_for_status()
    return response.json()

config = get("configuration/")
project = next(o["value"] for o in config["options"] if o["type"] == "DEFAULT_MAP")
print("MINERVA", config["version"], "- project", project)

maps = get(f"projects/{project}/models/")
for m in maps:
    print(m["idObject"], m["name"])

map_id = maps[0]["idObject"]
elements = get(f"projects/{project}/models/{map_id}/bioEntities/elements/",
               columns="id,name,type,references")
for e in elements[:5]:
    print(e["name"], e["type"], [f"{r['type']}:{r['resource']}" for r in e["references"]])
```

In December 2026, the output began like this:

```
MINERVA 22.0.7 - project covid19_map_29Jul2026
1384 overview
1360 HMOX1 pathway
1361 Adaptive immunity
```

If you prefer R, see [The same in R](#the-same-in-r). If all you want is the tables, you do not need to write any code: use the [export tool](README.md#use-in-the-terminal) in this repository, in Python or R.

## Common tasks

These addresses all start with `https://<server>/minerva/api/projects/<projectId>/`. Replace `<mapId>` with a map's `idObject`, or with `*` for all maps in the project.

| Task | Address (GET) |
| --- | --- |
| Project details | *(nothing more)* |
| List of maps | `models/` |
| Elements | `models/<mapId>/bioEntities/elements/` |
| Only proteins, only some fields | `models/<mapId>/bioEntities/elements/?type=Protein&columns=id,name` |
| Reactions | `models/<mapId>/bioEntities/reactions/` |
| Reactions of one element | `models/<mapId>/bioEntities/reactions/?participantId=<element id>` |
| Search | `models/*/bioEntities:search?query=SNCA&perfectMatch=true` |
| Publications cited in the maps | `models/*/publications/` |
| Annotation counts | `statistics` |
| Drugs by name | `drugs:search?query=aspirin` |
| Drugs that target an element | `drugs:search?target=ALIAS:<element id>` |
| Chemicals by name | `chemicals:search?query=stilbene%20oxide` |
| Data overlays | `overlays/` |
| Data of one overlay | `overlays/<overlayId>/models/*/bioEntities/` |
| The project's source file, often a zip | `:downloadSource`, directly after the project id, with no slash |

An empty list, `[]`, means that nothing was found. It is not an error.

### Find a gene and what it takes part in

Search returns only ids, so ask for the details in a second step. This continues the Python example above:

```python
base = f"projects/{project}/models/*/bioEntities"
map_names = {m["idObject"]: m["name"] for m in maps}

hits = get(f"{base}:search", query="ACE2", perfectMatch="true")
ids = [str(h["id"]) for h in hits if h["type"] == "ALIAS"]   # ALIAS means an element

for r in get(f"{base}/reactions/", participantId=",".join(ids), columns="id,modelId,type"):
    print(map_names[r["modelId"]], r["id"], r["type"])
```

ACE2 appears 41 times in the COVID-19 map. Sending all the ids together needs one request instead of 41.

### Build a network

A reaction refers to its participants by `aliasId`. To get names, look the ids up in the list of elements. This makes a simple edge list that Cytoscape or NetworkX can read:

```python
names = {e["id"]: e["name"] for e in elements}
reactions = get(f"projects/{project}/models/{map_id}/bioEntities/reactions/",
                columns="id,type,reactants,products,modifiers")

edges = []
for r in reactions:
    for product in r["products"]:
        for source in r["reactants"]:
            edges.append((names[source["aliasId"]], r["type"], names[product["aliasId"]]))
        for source in r["modifiers"]:
            edges.append((names[source["aliasId"]], source["type"], names[product["aliasId"]]))
```

This is a simplification. A modifier acts on the whole reaction, and here it is linked to each product instead. Names are also not unique, so use the ids as nodes if the copies of a protein must stay apart.

### Download a map as a file or an image

```bash
MAPS="$SERVER/api/projects/<projectId>/models"

# CellDesigner file
curl -o map.xml "$MAPS/<mapId>:downloadModel?handlerClass=lcsb.mapviewer.converter.model.celldesigner.CellDesignerXmlParser"

# PDF image
curl -o map.pdf "$MAPS/<mapId>:downloadImage?handlerClass=lcsb.mapviewer.converter.graphics.PdfImageGenerator"
```

Other values of `handlerClass`:

| Result | `handlerClass` |
| --- | --- |
| SBML | `lcsb.mapviewer.converter.model.sbml.SbmlParser` |
| SBGN-ML | `lcsb.mapviewer.converter.model.sbgnml.SbgnmlXmlConverter` |
| GPML (WikiPathways) | `lcsb.mapviewer.wikipathway.GpmlParser` |
| PNG | `lcsb.mapviewer.converter.graphics.PngImageGenerator` |
| SVG | `lcsb.mapviewer.converter.graphics.SvgImageGenerator` |

### Convert a file

The converter works on a file of your own, and does not add it to any project:

```bash
curl -X POST --data-binary @my_map.xml -H "Content-Type: text/plain" \
     -o my_map.gpml "$SERVER/api/convert/CellDesigner_SBML:GPML"
```

The formats are `CellDesigner_SBML`, `SBML`, `SBGN-ML` and `GPML`. For an image, use `convert/image/CellDesigner_SBML:png` (or `pdf`, `svg`) and `Content-Type: application/octet-stream`.

## The same in R

These examples use the `httr2` and `jsonlite` packages. `simplifyVector = TRUE` turns each list into a data frame.

**First requests:**

```r
library(httr2)

server <- "https://covid19map.elixir-luxembourg.org/minerva"

minerva <- function(path, ...) {
  request(paste0(server, "/api/", path)) |>
    req_url_query(...) |>
    req_perform() |>
    resp_body_json(simplifyVector = TRUE)
}

config <- minerva("configuration/")
project <- config$options$value[config$options$type == "DEFAULT_MAP"]
cat("MINERVA", config$version, "- project", project, "\n")

maps <- minerva(paste0("projects/", project, "/models/"))
print(maps[, c("idObject", "name")])

map_id <- maps$idObject[1]
base <- paste0("projects/", project, "/models/", map_id, "/bioEntities/")
elements <- minerva(paste0(base, "elements/"), columns = "id,name,type,references")
print(head(elements[, c("id", "name", "type")]))
print(elements$references[[2]][, c("type", "resource")])   # annotations of the second element
```

**Find a gene and what it takes part in:**

```r
everywhere <- paste0("projects/", project, "/models/*/bioEntities")

hits <- minerva(paste0(everywhere, ":search"), query = "ACE2", perfectMatch = "true")
ids <- hits$id[hits$type == "ALIAS"]
found <- minerva(paste0(everywhere, "/reactions/"),
                 participantId = paste(ids, collapse = ","), columns = "id,modelId,type")
found$map <- maps$name[match(found$modelId, maps$idObject)]
print(head(found[, c("map", "id", "type")]))
```

**Build a network:**

```r
reactions <- minerva(paste0(base, "reactions/"),
                     columns = "id,type,reactants,products,modifiers")

edges <- do.call(rbind, lapply(seq_len(nrow(reactions)), function(i) {
  reactants <- reactions$reactants[[i]]
  modifiers <- reactions$modifiers[[i]]
  sources <- data.frame(
    source = as.integer(c(reactants$aliasId, modifiers$aliasId)),
    type = c(rep(reactions$type[i], length(reactants$aliasId)), as.character(modifiers$type))
  )
  # Without a shared column, merge() pairs every source with every product.
  merge(sources, data.frame(target = as.integer(reactions$products[[i]]$aliasId)))
}))
edges$source <- elements$name[match(edges$source, elements$id)]
edges$target <- elements$name[match(edges$target, elements$id)]
print(head(edges))
```

## Element fields

Without `columns`, the server sends every field, which is slow on a large map. These are the fields people ask for most, and you can pass any of them to the export tool with `--columns`:

| Field | Content |
| --- | --- |
| `id`, `elementId`, `modelId` | Database number, identifier in the source file, map number |
| `name`, `fullName`, `symbol` | Names |
| `synonyms`, `formerSymbols` | Lists of other names |
| `type` | `Protein`, `Gene`, `RNA`, `Complex`, `Drug`, `Phenotype` ... |
| `references` | Annotations, each with a `type` (the database) and a `resource` (the identifier) |
| `notes` | Free text written by the curators |
| `complexId`, `compartmentId` | The `id` of the complex or compartment that contains the element |
| `linkedSubmodel` | The submap that opens from this element |
| `bounds` | Position and size on the map |

For reactions, `columns` accepts `id`, `reactionId`, `modelId`, `type`, `name`, `reactants`, `products`, `modifiers`, `references`, `notes`, `kineticLaw`, `lines`, `centerPoint` and `hierarchyVisibilityLevel`.

## Logging in

You need a login only for private projects, your own overlays, or changing something.

**Legacy API.** Send your login and password once. The answer contains a `token`, which is valid for 120 minutes:

```bash
curl -X POST "$SERVER/api/doLogin" --data-urlencode "login=your_login" --data-urlencode "password=your_password"

curl --cookie "MINERVA_AUTH_TOKEN=your_token" "$SERVER/api/projects/"
```

This is also the token that the export tool reads from the `MINERVA_TOKEN` environment variable. When you finish, `POST` to `api/doLogout` with the same cookie.

**New API.** Create an access token in your user panel on the MINERVA website. It can last up to a year, and you can cancel it at any time. Send it in a header:

```bash
curl -H "Authorization: Bearer your_token" "$SERVER/new_api/projects/"
```

A token gives access to everything your account can do. Keep it out of your code, and never commit it to GitHub.

## Using the new API

The ideas are the same, but several names and habits change:

| | Legacy API | New API |
| --- | --- | --- |
| Maps | `projects/<projectId>/models/` | `projects/<projectId>/maps/` |
| Elements | `models/<mapId>/bioEntities/elements/` | `maps/<mapId>/bio_entities/elements/` |
| Reactions | `models/<mapId>/bioEntities/reactions/` | `maps/<mapId>/bio_entities/reactions/` |
| Search | `models/*/bioEntities:search?query=` | `maps/*/bio_entities:search?query=` |
| Drugs | `drugs:search?query=` | `drugs:search?query=` |
| Default project | `configuration/`, then look for `DEFAULT_MAP` | `configuration/options/DEFAULT_MAP` |
| Map number | `idObject` | `id` |
| Kind of element or reaction | `type`, a word such as `Protein` | `sboTerm`, a [Systems Biology Ontology](https://www.ebi.ac.uk/sbo/) term such as `SBO:0000185` |
| Element in a reaction | `aliasId` | `element` |
| Download a map or image | `GET` with `handlerClass` | `POST` to `maps/<mapId>:download_map` or `:download_image`, with a JSON body |

The new API sends lists in pages. The results are in `content`, and `totalPages` tells you how many pages there are. If you read only the first page, you get 20 results and no warning, so always go through all of them:

```python
import requests

server = "https://your-server.org/minerva"

def get_all(path, token=None):
    """Return every item of a list in the new API."""
    headers = {"Authorization": f"Bearer {token}"} if token else {}
    items, page, pages = [], 0, 1
    while page < pages:
        response = requests.get(f"{server}/new_api/{path}", headers=headers,
                                params={"page": page, "size": 1000}, timeout=60)
        response.raise_for_status()
        data = response.json()
        items += data["content"]
        pages = data["totalPages"]
        page += 1
    return items

for project in get_all("projects/"):
    print(project["projectId"], project["name"])
```

`size` can be at most 10000. In R, the same function is:

```r
library(httr2)

server <- "https://your-server.org/minerva"

get_all <- function(path, token = NULL) {
  items <- list()
  page <- 0
  repeat {
    req <- request(paste0(server, "/new_api/", path)) |>
      req_url_query(page = page, size = 1000)
    if (!is.null(token)) req <- req_auth_bearer_token(req, token)
    data <- req |> req_perform() |> resp_body_json()
    items <- c(items, data$content)
    page <- page + 1
    if (page >= data$totalPages) return(items)
  }
}

for (project in get_all("projects/")) cat(project$projectId, project$name, "\n")
```

## When something goes wrong

| What you see | Likely reason |
| --- | --- |
| `401` or `403` | The content is not public, your token has expired, or your account lacks the permission. |
| `404` | A wrong project id, map id or address. Check spelling, capital letters and the slash at the end. |
| `429`, `502`, `503`, `504` | The server is busy or restarting. Wait, then try again a limited number of times. |
| `418`, or a page that says "Request Rejected" | A firewall in front of the server has refused you. Sending many requests in a short time is a common reason. Stop, and try again more slowly after a few hours. If it goes on, write to the people who run the server. |
| HTML instead of JSON | The address is a web page, not the API. Check that it contains `/minerva/api/` or `/minerva/new_api/`. |
| Exactly 20 results | You read only the first page of the new API. |
| Worked last month, now finds nothing | The project may have been replaced by a newer edition with a different `projectId`. List the projects again. |

## Good habits

- **Write down the version.** Save the project id, the MINERVA version and the date with your results. Maps are updated, and numeric ids belong to one uploaded edition of a map, so do not use them to compare two editions. Compare database identifiers instead.
- **Ask for less.** Use `columns`, and wait a second or two between requests. These are shared academic servers, and some block programs that go too fast.
- **Save what you download**, and work from the files instead of asking the server again.
- **Be careful with gene names in CSV files.** Excel can turn names such as `SEPT2` or `MARCH1` into dates when it opens a CSV. An `.xlsx` file made by the export tool does not have this problem.
- **Cite the map** you use as well as MINERVA. Most maps have their own publication and terms of use.

## Further reading

- [New API documentation, version 22](https://minerva.pages.uni.lu/api/22.0/new_api.html)
- [Legacy API documentation, version 22](https://minerva.pages.uni.lu/api/22.0/index.html). For another version, change the number in the address.
- [Release notes for version 22](https://minerva.pages.uni.lu/release_notes/v22.0/22.0.0/)
- Hoksza D, Gawron P, Ostaszewski M, Smula E, Schneider R. MINERVA API and plugins: opening molecular network analysis and visualization to the community. *Bioinformatics* 2019;35(21):4496–4498. [doi:10.1093/bioinformatics/btz286](https://doi.org/10.1093/bioinformatics/btz286)

*Based on the official documentation for MINERVA 20 to 22, as read on 25 December 2026.*
