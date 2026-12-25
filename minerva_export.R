# Export the contents of a MINERVA disease map to Excel or CSV files.
#
# This is the R version of minerva_export.py and writes the same tables.
#
# In R or RStudio:
#     source("minerva_export.R")
#     minerva_export()                                  # COVID-19 Disease Map
#     minerva_export("https://your-server.org/minerva/", reactions = TRUE)
#
# In a terminal:
#     Rscript minerva_export.R --server URL --reactions
#     Rscript minerva_export.R --help
#
# Packages: httr2 (1.1.0 or later), jsonlite and writexl, plus optparse for the
# terminal. See MINERVA_API_Guide.md for the API itself.

DEFAULT_SERVER <- "https://covid19map.elixir-luxembourg.org/minerva/"
ELEMENT_COLUMNS <- c("id", "name", "type", "references")
REACTION_COLUMNS <- c("id", "reactionId", "type",
                      "reactants", "modifiers", "products", "references")
MAX_FAILURES_IN_A_ROW <- 3


# Talking to the server ---------------------------------------------------------

# Return the decoded JSON answer of GET <server>/api/<path>, as nested lists.
# Query parameters are given by name: minerva_get(server, "projects/x/models/", id = 1)
minerva_get <- function(server, path, ..., token = Sys.getenv("MINERVA_TOKEN")) {
  request <- httr2::request(paste0(server_root(server), "/api/", path)) |>
    httr2::req_url_query(...) |>
    httr2::req_timeout(120) |>
    # Temporary failures are retried after 1, 2, 4 and 8 seconds, then reported.
    httr2::req_retry(
      max_tries = 5,
      retry_on_failure = TRUE,
      is_transient = \(resp) httr2::resp_status(resp) %in% c(429, 500, 502, 503, 504),
      backoff = \(attempt) 2^(attempt - 1)
    )
  if (nzchar(token)) {
    request <- httr2::req_options(request, cookie = paste0("MINERVA_AUTH_TOKEN=", token))
  }
  response <- httr2::req_perform(request)
  text <- httr2::resp_body_string(response)
  if (!jsonlite::validate(text)) {
    stop(errorCondition(
      paste(response$url, "did not return JSON. Is this a MINERVA server?"),
      class = "minerva_not_json"
    ))
  }
  jsonlite::fromJSON(text, simplifyVector = FALSE)
}

# List the projects you can read on a server.
minerva_projects <- function(server = DEFAULT_SERVER, token = Sys.getenv("MINERVA_TOKEN")) {
  projects <- minerva_get(server, "projects/", token = token)
  data.frame(
    projectId = vapply(projects, \(p) p$projectId, ""),
    name = vapply(projects, \(p) p$name %||% "", "")
  )
}

# Return the id of the project that the server opens by default, or NULL.
default_project <- function(server, token) {
  options <- minerva_get(server, "configuration/", token = token)$options
  Find(\(option) option$type == "DEFAULT_MAP", options)$value
}

with_scheme <- function(url) {
  if (grepl("://", url, fixed = TRUE)) url else paste0("https://", url)
}

# Reduce any address copied from a MINERVA page to https://host/minerva
server_root <- function(url) {
  url <- with_scheme(url)
  match <- regmatches(url, regexpr("^https?://[^?#]*?/minerva(?=[/?#]|$)", url, perl = TRUE))
  if (length(match)) match else paste0(sub("/*([?#].*)?$", "", url), "/minerva")
}

# Return the project id from an address such as .../minerva/?id=my_project, or NULL.
project_in_url <- function(url) {
  httr2::url_parse(with_scheme(url))$query$id
}


# Turning answers into tables ---------------------------------------------------

`%||%` <- function(x, y) if (is.null(x)) y else x

# as.character(100000L) is "1e+05" in R, which is useless as an id.
id_text <- function(id) format(id, scientific = FALSE, trim = TRUE)

# Turn a list of annotations into text such as "HGNC_SYMBOL:SNCA; UNIPROT:P37840".
format_references <- function(references) {
  paste(vapply(references, \(ref) paste0(ref$type, ":", ref$resource), ""), collapse = "; ")
}

# Turn one API value into something that fits in a single table cell.
format_value <- function(column, value) {
  if (is.null(value)) return(NA)
  if (column == "references") {
    value <- format_references(value)
  } else if (is.list(value)) {
    is_plain_list <- is.null(names(value)) && !any(vapply(value, is.list, NA))
    value <- if (is_plain_list) {
      paste(unlist(value), collapse = "; ")
    } else {
      as.character(jsonlite::toJSON(value, auto_unbox = TRUE, null = "null", digits = NA))
    }
  }
  if (!is.character(value)) return(value)
  # Excel files cannot hold control characters, which do turn up in map notes.
  value <- gsub("[\\x01-\\x08\\x0b\\x0c\\x0e-\\x1f]", "", value, perl = TRUE)
  if (nzchar(value)) value else NA
}

# Build a data frame from a list of rows, each a named list with one value per column.
as_table <- function(rows, columns) {
  table <- lapply(columns, \(col) unlist(lapply(rows, \(row) row[[col]])) %||% character())
  as.data.frame(setNames(table, columns), check.names = FALSE)
}

element_table <- function(elements, columns) {
  rows <- lapply(elements, \(el) {
    sapply(columns, \(col) format_value(col, el[[col]]), simplify = FALSE)
  })
  as_table(rows, columns)
}

# Describe each reaction by the names of its participants. A modifier is followed by
# its role, for example "ACE2 (Catalysis)". The ids are kept too, because names are not
# unique. An element with a blank name, such as a degradation symbol, appears as "[id]".
reaction_table <- function(reactions, elements) {
  names_by_id <- setNames(
    vapply(elements, \(el) trimws(el$name %||% ""), ""),
    vapply(elements, \(el) id_text(el$id), "")
  )
  label <- function(id) {
    name <- names_by_id[id]
    if (is.na(name) || !nzchar(name)) paste0("[", id, "]") else unname(name)
  }
  sides <- c("reactants", "modifiers", "products")
  rows <- lapply(reactions, function(reaction) {
    row <- list(
      id = reaction$id,
      reactionId = reaction$reactionId %||% NA,
      type = reaction$type %||% NA,
      references = format_value("references", reaction$references)
    )
    for (side in sides) {
      participants <- reaction[[side]]
      ids <- vapply(participants, \(p) id_text(p$aliasId), "")
      labels <- vapply(ids, label, "")
      if (side == "modifiers" && length(ids)) {
        labels <- paste0(labels, " (", vapply(participants, \(p) p$type, ""), ")")
      }
      row[[side]] <- format_value(side, as.list(unname(labels)))
      row[[paste0(side, "_ids")]] <- format_value(side, as.list(unname(ids)))
    }
    row
  })
  as_table(rows, c("id", "reactionId", "type", sides, paste0(sides, "_ids"), "references"))
}

# write.csv() damages Greek letters when R does not run in a UTF-8 locale, as on some
# servers, so the text is put together here and written byte for byte.
csv_cells <- function(column) {
  text <- if (is.numeric(column)) {
    vapply(column, base::format, "", digits = 15, scientific = FALSE)
  } else if (is.character(column)) {
    paste0('"', gsub('"', '""', column, fixed = TRUE), '"')
  } else {
    as.character(column)
  }
  ifelse(is.na(column), "", text)
}

write_table <- function(table, path) {
  if (endsWith(path, ".csv")) {
    rows <- do.call(paste, c(unname(lapply(table, csv_cells)), sep = ","))
    file <- file(path, open = "wb")
    on.exit(close(file))
    # The byte order mark makes Excel read accents and Greek letters correctly.
    writeLines(enc2utf8(c(paste0("\ufeff", paste(names(table), collapse = ",")), rows)),
               file, useBytes = TRUE)
  } else {
    # Excel refuses longer cells. Only long curators' notes come near this limit.
    is_text <- vapply(table, is.character, NA)
    table[is_text] <- lapply(table[is_text], substr, 1, 32767)
    writexl::write_xlsx(table, path)
  }
}


# The export --------------------------------------------------------------------

# Write the table(s) of one map and return its number of elements and reactions.
export_map <- function(server, project, map_id, columns, reactions, format, out, token) {
  file_name <- function(kind) file.path(out, paste0(kind, "_", id_text(map_id), ".", format))
  base <- paste0("projects/", project, "/models/", id_text(map_id), "/bioEntities/")

  # id and name are always requested, because the reaction table needs them.
  wanted <- unique(c("id", "name", columns))
  elements <- minerva_get(server, paste0(base, "elements/"),
                          columns = paste(wanted, collapse = ","), token = token)
  write_table(element_table(elements, columns), file_name("module"))
  if (!reactions) return(c(elements = length(elements), reactions = NA))

  found <- minerva_get(server, paste0(base, "reactions/"),
                       columns = paste(REACTION_COLUMNS, collapse = ","), token = token)
  write_table(reaction_table(found, elements), file_name("reactions"))
  c(elements = length(elements), reactions = length(found))
}

# Export every map of a project, or only map_ids. Without a project, use the one in the
# address or else the server's default. The result is a data frame with one row per
# exported map; its "failed" attribute holds the ids of the maps that failed.
minerva_export <- function(server = DEFAULT_SERVER, project = NULL, map_ids = NULL,
                           columns = ELEMENT_COLUMNS, reactions = FALSE,
                           format = c("xlsx", "csv"), out = "output", delay = 2,
                           token = Sys.getenv("MINERVA_TOKEN")) {
  format <- match.arg(format)
  project <- project %||% project_in_url(server) %||% default_project(server, token)
  if (is.null(project)) {
    stop("This server has no default project. Choose one with project; ",
         "minerva_projects() lists them.", call. = FALSE)
  }

  maps <- minerva_get(server, paste0("projects/", project, "/models/"), token = token)
  ids <- vapply(maps, \(m) as.numeric(m$idObject), 0)
  if (!is.null(map_ids)) {
    unknown <- setdiff(map_ids, ids)
    if (length(unknown)) {
      stop("Not in project ", project, ": map ", toString(id_text(unknown)), call. = FALSE)
    }
    maps <- maps[ids %in% map_ids]
    ids <- ids[ids %in% map_ids]
  }

  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  message("Project ", project, " on ", server_root(server), ": ", length(maps), " map(s)")

  summary <- list()
  failed <- c()
  failures_in_a_row <- 0
  for (i in seq_along(maps)) {
    if (failures_in_a_row == MAX_FAILURES_IN_A_ROW) {
      message("Stopping: the server is down or is refusing requests. Try again later.")
      failed <- c(failed, ids[i:length(ids)])
      break
    }
    if (i > 1) Sys.sleep(delay)
    name <- maps[[i]]$name %||% ""
    message("[", i, "/", length(maps), "] ", name, " (id ", id_text(ids[i]), ") ... ",
            appendLF = FALSE)

    # Only server problems are caught here. Anything else is a bug and should be seen.
    report <- function(error) {
      message("failed: ", conditionMessage(error))
      NULL
    }
    counts <- tryCatch(
      export_map(server, project, ids[i], columns, reactions, format, out, token),
      httr2_http = report, httr2_failure = report, minerva_not_json = report
    )
    if (is.null(counts)) {
      failed <- c(failed, ids[i])
      failures_in_a_row <- failures_in_a_row + 1
      next
    }
    failures_in_a_row <- 0
    message(counts[["elements"]], " elements",
            if (reactions) paste0(", ", counts[["reactions"]], " reactions"))
    summary[[length(summary) + 1]] <- list(
      map_id = ids[i], name = name,
      elements = counts[["elements"]], reactions = counts[["reactions"]]
    )
  }

  result <- as_table(summary, c("map_id", "name", "elements", if (reactions) "reactions"))
  write_table(result, file.path(out, paste0("maps.", format)))
  message("Files are in ", normalizePath(out))
  if (length(failed)) {
    message(length(failed), " map(s) not exported: ", paste(id_text(failed), collapse = ","))
  }
  attr(result, "failed") <- failed
  invisible(result)
}


# Running from a terminal -------------------------------------------------------

main <- function() {
  option <- optparse::make_option
  parser <- optparse::OptionParser(
    usage = "Rscript minerva_export.R [options]",
    description = "Export the elements and reactions of a MINERVA disease map.",
    epilogue = paste("For a map that needs a login, put an access token in the",
                     "MINERVA_TOKEN environment variable."),
    option_list = list(
      option("--server", default = DEFAULT_SERVER,
             help = "address of the MINERVA server (default: %default)"),
      option("--project", type = "character",
             help = "project id (default: the server's default project)"),
      option("--list-projects", action = "store_true", default = FALSE, dest = "list_projects",
             help = "list the projects you can read, then stop"),
      option("--map-id", type = "character", dest = "map_id",
             help = "export only these maps, separated by commas (default: all maps)"),
      option("--columns", default = paste(ELEMENT_COLUMNS, collapse = ","),
             help = "element fields to export (default: %default)"),
      option("--reactions", action = "store_true", default = FALSE,
             help = "also export the reactions"),
      option("--format", default = "xlsx", help = "xlsx or csv (default: %default)"),
      option("--out", default = "output", help = "folder for the files (default: %default)"),
      option("--delay", type = "double", default = 2,
             help = "seconds to wait between maps (default: %default)")
    )
  )
  args <- optparse::parse_args(parser)
  split_commas <- function(text) trimws(strsplit(text, ",", fixed = TRUE)[[1]])

  if (args$list_projects) {
    projects <- minerva_projects(args$server)
    cat(paste0(projects$projectId, "\t", projects$name, "\n"), sep = "")
    return(0)
  }
  result <- minerva_export(
    server = args$server, project = args$project,
    map_ids = if (!is.null(args$map_id)) as.numeric(split_commas(args$map_id)),
    columns = split_commas(args$columns), reactions = args$reactions,
    format = args$format, out = args$out, delay = args$delay
  )
  if (length(attr(result, "failed"))) 1 else 0
}

if (!interactive() && sys.nframe() == 0L) {
  status <- tryCatch(main(), error = function(error) {
    message("Error: ", conditionMessage(error))
    if (inherits(error, c("httr2_http_401", "httr2_http_403"))) {
      message("This content needs a login. Put a valid access token in MINERVA_TOKEN.")
    }
    1
  })
  quit(status = status)
}
