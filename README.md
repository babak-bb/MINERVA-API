# MINERVA-API

Accessing the [MINERVA](https://minerva.pages.uni.lu/) API with Python and R code.

MINERVA is a web platform for exploring disease maps. Everything you see in a map can also be read by a program, through the platform's REST API. This repository has a guide and a tool to help with that:

| File | What it is |
| --- | --- |
| [MINERVA_API_Guide.md](MINERVA_API_Guide.md) | A short, practical guide to the API, with examples you can copy |
| [minerva_export.py](minerva_export.py) | A Python script that saves the elements and reactions of any MINERVA map as Excel or CSV tables |
| [minerva_export.R](minerva_export.R) | The same tool in R, for RStudio or the terminal |

This repository is about the API. MINERVA plugins are covered separately, in the [MINERVA-Plugins](https://github.com/babak-bb/MINERVA-Plugins) repository.

The Python and R versions have the same options and write the same tables, so choose the language you prefer.

## Install

```bash
git clone https://github.com/babak-bb/MINERVA-API.git
cd MINERVA-API
```

**Python** 3.9 or later:

```bash
pip install -r requirements.txt
```

**R** 4.1 or later. The `optparse` package is needed only in the terminal:

```r
install.packages(c("httr2", "jsonlite", "writexl", "optparse"))
```

## Use in the terminal

These examples use Python. For R, replace `python minerva_export.py` with `Rscript minerva_export.R`.

Export the [COVID-19 Disease Map](https://covid19map.elixir-luxembourg.org/minerva/), which is the default:

```bash
python minerva_export.py
```

Export another map, with its reactions. You can paste the address straight from your browser:

```bash
python minerva_export.py --server "https://your-server.org/minerva/?id=your_project" --reactions
```

See which projects a server has:

```bash
python minerva_export.py --server https://your-server.org/minerva/ --list-projects
```

| Option | Meaning | Default |
| --- | --- | --- |
| `--server` | Address of the MINERVA server | COVID-19 Disease Map |
| `--project` | Project id | The project in the address, or else the server's default |
| `--list-projects` | List the projects you can read, then stop | |
| `--map-id` | Export only these maps: one id, or several separated by commas | All maps in the project |
| `--columns` | Element fields to export, separated by commas | `id,name,type,references` |
| `--reactions` | Also export the reactions | Off |
| `--format` | `xlsx` or `csv` | `xlsx` |
| `--out` | Folder for the files | `output` |
| `--delay` | Seconds to wait between maps | 2 |

The [guide](MINERVA_API_Guide.md#element-fields) lists the element fields you can ask for.

## Use in RStudio

```r
source("minerva_export.R")

minerva_projects("https://your-server.org/minerva/")

minerva_export()                          # the COVID-19 Disease Map
minerva_export(
  "https://your-server.org/minerva/",
  project = "your_project",
  reactions = TRUE,
  out = "my_map"
)
```

The arguments are the same as the options above: `server`, `project`, `map_ids`, `columns`, `reactions`, `format`, `out` and `delay`. Give `map_ids` and `columns` as vectors, such as `map_ids = c(1360, 1361)`.

## Maps that need a login

Put an access token in the `MINERVA_TOKEN` environment variable. The guide explains [how to get one](MINERVA_API_Guide.md#logging-in). Do not write the token in the script or commit it.

```bash
export MINERVA_TOKEN=your_token        # Windows PowerShell: $env:MINERVA_TOKEN = "your_token"
python minerva_export.py --server https://your-server.org/minerva/ --project your_project
```

In RStudio, use `Sys.setenv(MINERVA_TOKEN = "your_token")` in the console.

## What you get

- `module_<map id>.xlsx`: one row per element.
- `reactions_<map id>.xlsx`: one row per reaction, with the names and ids of its reactants, modifiers and products. Only with `--reactions`.
- `maps.xlsx`: the name of each map id, and how many rows were exported.

Annotations are written as `database:identifier`, separated by semicolons:

| id | name | type | references |
| --- | --- | --- | --- |
| 264 | SNCA | Protein | HGNC_SYMBOL:SNCA; UNIPROT:P37840 |

The part before the first colon is the database. Some identifiers contain a colon of their own, such as `GO:GO:0005576`.

An Excel cell holds at most 32,767 characters, so longer text, such as very long `notes`, is cut in `.xlsx` files. Use `--format csv` to keep all of it.

In the reactions table, each modifier is followed by its role, such as `NAPRT (Catalysis)`. An element without a name, such as a degradation symbol, is shown as its id in square brackets.

If the server has a temporary problem, the tool tries again a few times. A map that still fails is reported at the end, and the other maps are exported as usual. After three failures in a row it stops, so that it does not keep sending requests to a server that is down or is refusing them.

## The original script

`covidExtractor.py` was the first version of this tool and worked only with the COVID-19 Disease Map. The command still works and still writes `module_<id>.xlsx` to the current folder, but it now runs `minerva_export.py`. Two things in its output differ: the `references` column holds readable text instead of raw API data, and there is an extra `maps.xlsx`.
