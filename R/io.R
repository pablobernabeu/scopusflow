#' Read and write 'Scopus' record sets
#'
#' Save a [scopus_records] tibble to disk and read it back, with a stable
#' round-trip. The file extension selects the format. An `.rds` file preserves
#' the types and class exactly, while a `.csv` file is portable plain text.
#' The optional `authkeywords` column a `view = "COMPLETE"` retrieval adds
#' (see [scopus_records()]) round-trips through both formats, and so do the
#' columns `fields = "extended"` adds. A `.csv` file reads them back as text,
#' apart from the integer `open_access`, so an ISSN keeps its leading zeros.
#' The attributes a live retrieval carries, including `retrieved_at` and
#' `scopusflow_version` (see [scopus_fetch()]), survive the `.rds` form only:
#' `.csv` is a table of columns and cannot hold them, so save as `.rds` when a
#' set is a baseline to be compared against later.
#'
#' A `.csv` file is written and read as UTF-8 in every locale. One written by
#' another tool reads back as well, provided that it is encoded as UTF-8, is
#' separated by commas and spells at least one column as [scopus_records()]
#' does. A file in another encoding, as spreadsheet software can save one,
#' raises a `scopus_error_bad_input` error that asks for it to be saved as
#' UTF-8. A file with none of those columns raises an error of the same class
#' that names the columns it has. A record column that the file lacks is filled
#' with `NA`. A blank field reads as missing, since pandas and spreadsheet
#' software write a missing value that way, and so does the text `NA`, which R
#' writes for one. A field that holds the word `NA` itself therefore reads as
#' missing too.
#'
#' Any other column, such as a screening decision that you added, is kept after
#' the record columns. The `.rds` form keeps its type. From a `.csv` file, it
#' takes the type its values suggest, as [utils::type.convert()] finds it, so a
#' code such as `007` becomes the number 7, and `0x1A` the number 26, which the
#' Python package keeps as text. A column with a whole number of
#' 9007199254740992 (2^53) or more, such as a long identifier, stays text,
#' because a number in R would lose its last digits. The Python package reads
#' such a column as whole numbers when no value is missing and all of them fit
#' in 64 bits, and otherwise keeps it as text too.
#'
#' @param x A [scopus_records] tibble to write.
#' @param path Explicit file path. The functions read from, or write to, exactly
#'   this path and leave the working directory alone. Parent directories are
#'   assumed to exist already.
#' @return `write_scopus_records()` returns `x` invisibly. `read_scopus_records()`
#'   returns a [scopus_records] tibble.
#' @examples
#' # A round trip on the bundled corpus of real articles, which stands in for
#' # a retrieval of your own because 'Scopus' records may not be redistributed.
#' # The .rds form restores the object exactly.
#' rds <- tempfile(fileext = ".rds")
#' write_scopus_records(example_records, rds)
#' identical(read_scopus_records(rds), example_records)
#'
#' # The .csv form is portable plain text and reads back to the same schema.
#' csv <- tempfile(fileext = ".csv")
#' write_scopus_records(example_records, csv)
#' head(read_scopus_records(csv))
#' @export
write_scopus_records <- function(x, path) {
  if (!is_scopus_records(x)) {
    scopus_abort_bad_input(
      "`x` must be a `scopus_records` object."
    )
  }
  scopus_check_path(path)
  switch(
    scopus_path_format(path),
    rds = saveRDS(x, path),
    csv = scopus_write_csv(as.data.frame(x), path)
  )
  invisible(x)
}

# Text artifacts carry LF line endings and UTF-8 bytes on every platform.
# Written through a text-mode connection on Windows, each "\n" would be
# translated to CRLF, so the connection is opened in binary mode, where no
# translation happens. `useBytes = TRUE` stops writeLines() translating the
# text to the session's native encoding first, which in a C or single-byte
# locale writes each character it cannot encode as the text <U+00ED>.
scopus_write_lines <- function(text, path) {
  con <- file(path, open = "wb")
  on.exit(close(con))
  writeLines(enc2utf8(text), con, sep = "\n", useBytes = TRUE)
  invisible(path)
}

# write.csv() counterpart of scopus_write_lines(): the line endings come from
# the connection, not from write.csv() itself, so a binary-mode connection
# keeps CSV output LF-terminated on Windows too. write.csv() has no
# `useBytes`, so the text columns are converted to UTF-8 and then marked as
# native, whose bytes it writes untouched in any locale.
scopus_write_csv <- function(x, path) {
  con <- file(path, open = "wb")
  on.exit(close(con))
  utils::write.csv(scopus_whole_digits(scopus_utf8_bytes(x)), file = con, row.names = FALSE)
  invisible(path)
}

# write.csv() gives a number 15 significant digits, so a whole number of 16
# digits whose last ones are nearly all zeros, such as 1000000000000001, comes
# out as 1e+15, and two identifiers become one. A column with a number of that
# length goes out as text, with every digit of the long numbers and the others
# as write.csv() writes them. From 2^53 on, a double may have lost digits already.
scopus_whole_digits <- function(x) {
  for (nm in names(x)) {
    col <- x[[nm]]
    if (!is.double(col) || is.object(col)) next
    long <- !is.na(col) & abs(col) >= 1e15 & abs(col) < 2^53 & col == trunc(col)
    if (any(long)) {
      text <- as.character(col)
      text[long] <- sprintf("%.0f", col[long])
      text[is.na(col)] <- NA
      x[[nm]] <- text
    }
  }
  x
}

scopus_utf8_bytes <- function(x) {
  for (nm in names(x)) {
    if (is.character(x[[nm]])) {
      col <- enc2utf8(x[[nm]])
      Encoding(col) <- "unknown"
      x[[nm]] <- col
    }
  }
  x
}

#' @rdname write_scopus_records
#' @export
read_scopus_records <- function(path) {
  scopus_check_path(path)
  if (!file.exists(path)) {
    scopus_abort_bad_input(
      sprintf("File not found: %s", path)
    )
  }
  fmt <- scopus_path_format(path)
  if (fmt == "rds") {
    obj <- readRDS(path)
    if (!is_scopus_records(obj)) {
      scopus_abort_bad_input(
        "The .rds file does not contain a `scopus_records` object."
      )
    }
    return(obj)
  }
  # pandas, and with it the Python twin, and spreadsheet software write a
  # missing value as an empty field, where R writes NA, so both read as
  # missing. Read as "", a blank identifier was an identifier to the rule of
  # scopusflow 0.4.0, which merged every such record into one. The file is
  # UTF-8 whatever the session's locale. Column names are read as they stand,
  # so that one the user added comes back under its own name. The encoding is
  # checked first, since invalid text stops the functions that read the names,
  # and then the header, because the rows of a file separated by another
  # character need not parse at all.
  scopus_check_utf8(path)
  scopus_check_record_columns(scopus_csv_header(path))
  raw <- utils::read.csv(path, stringsAsFactors = FALSE, colClasses = "character",
                         na.strings = c("NA", ""), encoding = "UTF-8",
                         check.names = FALSE)
  names(raw) <- scopus_strip_bom(names(raw))
  scopus_coerce_records(raw)
}

# Refuse a file that is not UTF-8, such as one that spreadsheet software saved
# in a Windows encoding. R reads it without a message, and the invalid text in a
# title or a name then stops an export with an untyped error. The Python twin
# writes the same message. The connection is binary, because a text one follows
# options(encoding =), and R then converts the file and stops reading at the
# first invalid byte. A null byte is skipped, since it would hide the rest of
# its line.
scopus_check_utf8 <- function(path, call = rlang::caller_env()) {
  con <- file(path, open = "rb")
  on.exit(close(con))
  if (all(validUTF8(readLines(con, warn = FALSE, skipNul = TRUE)))) {
    return(invisible(path))
  }
  scopus_abort_bad_input(
    paste("The file must be encoded as UTF-8. Save it again in that encoding,",
          "which spreadsheet software may list as 'CSV UTF-8'."),
    call = call
  )
}

# The column names of a CSV file, from its first line that is not blank and
# without a byte-order mark. An empty file has none.
scopus_csv_header <- function(path) {
  if (file.size(path) == 0) {
    return(character())
  }
  header <- utils::read.csv(path, header = FALSE, nrows = 1L, colClasses = "character",
                            na.strings = character(), encoding = "UTF-8")
  scopus_strip_bom(unlist(header, use.names = FALSE))
}

# Without the byte-order mark that spreadsheet software writes at the start of a
# file. R drops it in a UTF-8 locale alone, and elsewhere it stays part of the
# first name.
scopus_strip_bom <- function(names) sub("^\ufeff", "", names)

# Refuse a file that holds no column of a record set. One column is enough,
# since a file written elsewhere may lack the rest.
scopus_check_record_columns <- function(found, call = rlang::caller_env()) {
  known <- c(scopus_records_columns(), "authkeywords", scopus_extended_columns("COMPLETE"))
  if (any(found %in% known)) {
    return(invisible(found))
  }
  scopus_abort_bad_input(
    paste0(
      "The file must have record columns such as `scopus_id`, `doi` or `title`. ",
      scopus_found_columns(found),
      if (length(found) == 1L) " Its fields must be separated by commas."
    ),
    call = call
  )
}

# The sentence that names the columns an input has, the first ten of them when
# there are more. The Python twin writes the same sentence.
scopus_found_columns <- function(found) {
  if (length(found) == 0L) {
    return("Found no columns.")
  }
  shown <- paste(sprintf("'%s'", utils::head(found, 10L)), collapse = ", ")
  more <- length(found) - 10L
  sprintf("Found %s%s.", shown, if (more > 0L) sprintf(" and %d more", more) else "")
}

# Coerce a read-in data frame back to the typed scopus_records schema. A
# COMPLETE-view record set carries an extra authkeywords column beyond the
# standard schema, and a set retrieved with fields = "extended" carries the
# extended columns. Each one present is kept, in the order the records put it,
# and so is every other column, after them, so the CSV round-trip is stable for
# every view and set of fields, and no column is silently dropped on read. The
# file is read as text throughout, so an ISSN or a PubMed identifier keeps any
# leading zeros. Only the other columns are then converted, as the Python twin's
# are. A column of T or F alone stays text, since they can be codes, and so does
# one with a long whole number. A column without a name, such as the row numbers
# write.csv() adds by default, is named "X", as read.csv() itself names it.
scopus_coerce_records <- function(raw) {
  cols <- scopus_records_columns()
  if ("authkeywords" %in% names(raw)) cols <- union(cols, "authkeywords")
  cols <- union(cols, intersect(scopus_extended_columns("COMPLETE"), names(raw)))
  names(raw)[is.na(names(raw)) | !nzchar(names(raw))] <- "X"
  names(raw) <- make.unique(names(raw))
  extra <- setdiff(names(raw), cols)
  for (nm in cols) {
    if (is.null(raw[[nm]])) raw[[nm]] <- rep(NA, nrow(raw))
  }
  int_cols <- intersect(c("entry_number", "year", "citations", "open_access"), cols)
  for (nm in int_cols) {
    raw[[nm]] <- suppressWarnings(as.integer(raw[[nm]]))
  }
  char_cols <- setdiff(cols, int_cols)
  for (nm in char_cols) {
    raw[[nm]] <- as.character(raw[[nm]])
  }
  for (nm in extra) {
    if (!all(raw[[nm]] %in% c("T", "F", NA)) && !scopus_long_number(raw[[nm]])) {
      raw[[nm]] <- utils::type.convert(raw[[nm]], na.strings = "NA", as.is = TRUE)
    }
  }
  tibble::new_tibble(as.list(raw[c(cols, extra)]), nrow = nrow(raw), class = "scopus_records")
}

# TRUE when a column read as text holds a whole number of 2^53 or more. A double
# does not hold every whole number from there on, so two long identifiers read
# as numbers could become one. type.convert(numerals = "no.loss") is no way
# round it, because it also leaves as text a decimal of 16 or 17 significant
# digits, as Python writes a relevance score. A hexadecimal number counts too,
# since type.convert() reads one. A number after a wide space gives NA here, and
# type.convert() leaves it as text.
scopus_long_number <- function(x) {
  whole <- x[grepl("^[[:space:]]*[+-]?([0-9]+|0[xX][0-9a-fA-F]+)[[:space:]]*$", x)]
  any(abs(suppressWarnings(as.numeric(whole))) >= 2^53, na.rm = TRUE)
}

scopus_check_path <- function(path, call = rlang::caller_env()) {
  if (!is.character(path) || length(path) != 1L || is.na(path) || !nzchar(path)) {
    scopus_abort_bad_input(
      "`path` must be a single non-empty file path.",
      call = call
    )
  }
  invisible(path)
}

scopus_path_format <- function(path) {
  ext <- tolower(tools::file_ext(path))
  switch(
    ext,
    rds = "rds",
    csv = "csv",
    scopus_abort_bad_input(
      sprintf("Unsupported file extension '.%s'. Use '.rds' or '.csv'.", ext)
    )
  )
}
