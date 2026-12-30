make_records <- function() {
  scopus_records(load_page_fixture()[["search-results"]], query = "q")
}

test_that("CSV round-trips the standard schema", {
  recs <- make_records()
  path <- withr::local_tempfile(fileext = ".csv")
  write_scopus_records(recs, path)
  back <- read_scopus_records(path)
  expect_s3_class(back, "scopus_records")
  expect_equal(names(back), scopusflow:::scopus_records_columns())
  expect_equal(back$doi, recs$doi)
  expect_equal(back$year, recs$year)
  expect_type(back$citations, "integer")
})

test_that("RDS round-trips exactly", {
  recs <- make_records()
  path <- withr::local_tempfile(fileext = ".rds")
  write_scopus_records(recs, path)
  expect_identical(read_scopus_records(path), recs)
})

test_that("an empty record set round-trips through CSV", {
  empty <- scopus_records(list(entry = list()))
  path <- withr::local_tempfile(fileext = ".csv")
  write_scopus_records(empty, path)
  back <- read_scopus_records(path)
  expect_equal(nrow(back), 0L)
  expect_type(back$year, "integer")
})

test_that("a COMPLETE-view authkeywords column survives the CSV round-trip", {
  recs <- scopus_records(
    list(entry = list(list(`prism:doi` = "10.1/a",
                           authkeywords = "graphene | supercapacitor"))),
    query = "q", view = "COMPLETE"
  )
  path <- withr::local_tempfile(fileext = ".csv")
  write_scopus_records(recs, path)
  back <- read_scopus_records(path)
  expect_true("authkeywords" %in% names(back))
  expect_equal(back$authkeywords, "graphene | supercapacitor")
})

test_that("an extended record set round-trips through CSV, ISSN zeros and all", {
  # read_scopus_records() kept the core columns and authkeywords alone, so
  # every extended column was lost on the way back. The ISSN begins with
  # zeros, which a reader that inferred types would drop as well.
  fx <- extended_fixture()
  recs <- scopus_records(list(entry = list(fx$complete)), query = fx$query,
                         view = "COMPLETE", fields = "extended")
  path <- withr::local_tempfile(fileext = ".csv")
  write_scopus_records(recs, path)
  back <- read_scopus_records(path)
  expect_record_row(back, fx$expected$complete)
  expect_identical(back$issn, "00368075")

  # The .rds form restores the object exactly, as it does for the core fields.
  rds <- withr::local_tempfile(fileext = ".rds")
  write_scopus_records(recs, rds)
  expect_identical(read_scopus_records(rds), recs)
})

test_that("a title with comma, quote and newline survives CSV round-trip", {
  recs <- scopus_records(list(entry = list(
    list(`dc:identifier` = "SCOPUS_ID:1", `prism:doi` = "10.1/a",
         `dc:title` = "A \"tricky\", title\nwith breaks")
  )))
  path <- withr::local_tempfile(fileext = ".csv")
  write_scopus_records(recs, path)
  expect_equal(read_scopus_records(path)$title, recs$title)
})

test_that("non-ASCII names survive the CSV round trip in a non-UTF-8 locale", {
  # R translates a string to the session's native encoding on its way to a
  # connection, and in a C or single-byte locale it spells every character it
  # cannot encode as the text <U+00ED>, so the file no longer held the name.
  withr::local_locale(c(LC_CTYPE = "C"))
  recs <- scopus_records(list(entry = list(
    list(`dc:identifier` = "SCOPUS_ID:1", `prism:doi` = "10.1/a",
         `dc:title` = "Graphene – a study",
         `dc:creator` = "A.I. Mtz-Enríquez")
  )))
  path <- withr::local_tempfile(fileext = ".csv")
  write_scopus_records(recs, path)
  bytes <- readBin(path, "raw", file.size(path))
  expect_false(grepl("<U+", rawToChar(bytes), fixed = TRUE))
  expect_true(grepRaw(charToRaw(enc2utf8("Mtz-Enríquez")), bytes, fixed = TRUE) > 0L)
  back <- read_scopus_records(path)
  expect_identical(back$authors, recs$authors)
  expect_identical(back$title, recs$title)
})

test_that("text files are written as UTF-8 in a non-UTF-8 locale", {
  # The search record, the app's script and the exports go through this helper.
  withr::local_locale(c(LC_CTYPE = "C"))
  path <- withr::local_tempfile(fileext = ".md")
  scopusflow:::scopus_write_lines(c("# Mtz-Enríquez", "Д. М."), path)
  bytes <- readBin(path, "raw", file.size(path))
  expect_identical(bytes, charToRaw(enc2utf8("# Mtz-Enríquez\nД. М.\n")))
})

test_that("a CSV the Python twin wrote reads back with its blanks missing", {
  # pandas, and so the Python twin, writes a missing value as an empty field,
  # where R writes NA. Read as "", a blank identifier was taken for an
  # identifier by the rule of scopusflow 0.4.0, which merged every such record
  # into one, while the Python twin reads the same file with the identifiers
  # missing and falls back to the DOI. The file is byte-identical to the Python
  # twin's tests/fixtures/blank-fields.csv, whose suite asserts the same.
  withr::local_locale(c(LC_CTYPE = "C"))
  fx <- read_scopus_records(test_path("fixtures", "blank-fields.csv"))
  expect_equal(nrow(fx), 5L)
  expect_identical(is.na(fx$scopus_id), c(TRUE, TRUE, TRUE, FALSE, TRUE))
  expect_identical(is.na(fx$doi), c(FALSE, FALSE, FALSE, FALSE, TRUE))
  expect_true(is.na(fx$publication[5]))
  # The file is UTF-8 whatever the session's locale.
  expect_identical(fx$authors[1], "A.I. Mtz-Enríquez")
  # Rows 1 and 2 share a DOI in two spellings and carry no identifier, so every
  # rule keeps one of them, and the twins keep the same rows.
  for (rule in c("id_or_shared_doi", "id_or_doi", "id_then_doi")) {
    kept <- scopus_combine(fx, dedupe = rule)
    expect_identical(kept$title, fx$title[-2], label = rule)
  }
})

test_that("the record CSV carries LF line endings on every platform", {
  path <- withr::local_tempfile(fileext = ".csv")
  write_scopus_records(make_records(), path)
  expect_false(any(readBin(path, "raw", file.size(path)) == as.raw(0x0d)))
})

test_that("scopus_write_lines writes LF endings on every platform", {
  # The app's script download writes through this helper, so pinning it here
  # covers that path too.
  path <- withr::local_tempfile(fileext = ".R")
  scopusflow:::scopus_write_lines(c("library(scopusflow)", "example_records"), path)
  bytes <- readBin(path, "raw", file.size(path))
  expect_false(any(bytes == as.raw(0x0d)))
  expect_equal(readLines(path), c("library(scopusflow)", "example_records"))
})

test_that("unsupported extensions are rejected", {
  recs <- make_records()
  path <- withr::local_tempfile(fileext = ".txt")
  expect_error(write_scopus_records(recs, path), class = "scopus_error_bad_input")
})

test_that("reading a missing file errors", {
  expect_error(read_scopus_records(tempfile(fileext = ".rds")),
               class = "scopus_error_bad_input")
})

test_that("writing requires scopus_records", {
  expect_error(write_scopus_records(data.frame(a = 1), tempfile(fileext = ".csv")),
               class = "scopus_error_bad_input")
})

test_that("as_bibliometrix maps to tag columns", {
  recs <- make_records()
  m <- as_bibliometrix(recs)
  expect_s3_class(m, "bibliometrixDB")
  expect_true(all(c("AU", "TI", "SO", "DI", "PY", "TC", "DB") %in% names(m)))
  expect_equal(unique(m$DB), "SCOPUS")
  expect_equal(m$DI, recs$doi)
  # bibliometrix writes a 'Scopus' author without full stops.
  expect_identical(recs$authors[1], "Zhang F.")
  expect_equal(m$AU[1], "ZHANG F")
})

test_that("a CSV without any record column is refused, with the columns it has", {
  # Taken for a record set, such a file would read as nothing but missing values.
  path <- withr::local_tempfile(fileext = ".csv")
  foreign <- data.frame(Authors = "Li X.", Title = "Invented", Year = 2020, DOI = "10.5555/a")
  utils::write.csv(foreign, path, row.names = FALSE)
  expect_error(
    read_scopus_records(path), class = "scopus_error_bad_input", fixed = TRUE,
    regexp = paste("The file must have record columns such as `scopus_id`, `doi` or `title`.",
                   "Found 'Authors', 'Title', 'Year', 'DOI'.")
  )
  # A semicolon-separated file, as spreadsheet software saves in many locales,
  # whose rows need not even hold the same number of commas.
  writeLines(c("doi;title;year", rep("10.1/a;A, b;2020", 6L)), path)
  expect_error(
    read_scopus_records(path), class = "scopus_error_bad_input", fixed = TRUE,
    regexp = "Found 'doi;title;year'. Its fields must be separated by commas."
  )
  # Only the first ten names are listed, and an empty file has none.
  writeLines(paste0("c", 1:14, collapse = ","), path)
  expect_error(read_scopus_records(path), regexp = "'c9', 'c10' and 4 more.", fixed = TRUE)
  file.create(path)
  expect_error(read_scopus_records(path), class = "scopus_error_bad_input",
               regexp = "Found no columns.", fixed = TRUE)
})

test_that("a CSV with some of the record columns still reads, with or without rows", {
  path <- withr::local_tempfile(fileext = ".csv")
  writeLines(c("\ufeffdoi,Journal", "10.1/a,J"), path, useBytes = TRUE)
  back <- read_scopus_records(path)
  expect_identical(back$doi, "10.1/a")
  expect_identical(back$title, NA_character_)
  expect_identical(back$Journal, "J")
  # R drops the byte-order mark itself in a UTF-8 locale alone.
  withr::with_locale(c(LC_CTYPE = "C"), back <- read_scopus_records(path))
  expect_identical(back$doi, "10.1/a")
  writeLines("doi,Journal", path)
  back <- read_scopus_records(path)
  expect_identical(nrow(back), 0L)
  expect_named(back, c(scopusflow:::scopus_records_columns(), "Journal"))
})

test_that("a column the user added comes back from CSV", {
  recs <- example_records[1:3, ]
  recs$include <- c("yes", "no", NA)
  recs[["note 1"]] <- c("007", "None", "a \"b\",\nc")
  recs$score <- c(1.5, NA, 3)
  recs$rater <- c(2L, 1L, 2L)
  recs$kept <- c(TRUE, FALSE, NA)
  recs$code <- c("T", "F", "T")
  path <- withr::local_tempfile(fileext = ".csv")
  write_scopus_records(recs, path)
  back <- read_scopus_records(path)
  expect_identical(names(back), names(recs))
  expect_identical(as.data.frame(back)[11:16], as.data.frame(recs)[11:16])
  # A second trip changes nothing.
  write_scopus_records(back, path)
  expect_identical(read_scopus_records(path), back)
  # The row numbers another tool wrote have no name of their own.
  utils::write.csv(as.data.frame(recs), path)
  expect_identical(read_scopus_records(path)$X, 1:3)
})

test_that("only an empty field and NA read as missing, as in the Python twin", {
  # The Python suite asserts the same values on a byte-identical file.
  fx <- read_scopus_records(test_path("fixtures", "added-columns.csv"))
  expect_identical(fx$title, c("None", "null", "nan", "N/A"))
  expect_identical(fx$doi, c("10.1000/fixture.a", "10.1000/fixture.b", "10.1000/fixture.c", NA))
  expect_identical(fx$year, c(2020L, 2021L, NA, NA))
  expect_identical(fx$include, c("yes", "no", NA, NA))
  expect_identical(fx[["note 1"]], c("007", "1.0", "N/A", "NaN, twice"))
})

test_that("a long whole number in an added column keeps every digit", {
  # The Python suite asserts the same values on a byte-identical file. A double
  # holds every whole number below 2^53 alone, so two long identifiers read as
  # numbers could become one, and the wrong values were then written back.
  fx <- read_scopus_records(test_path("fixtures", "long-numbers.csv"))
  expect_identical(fx$screening_key, c("123456789012345671", NA, "123456789012345673"))
  expect_identical(fx$export_key, c("18446744073709551613", NA, "18446744073709551611"))
  expect_identical(fx$complete_key,
                   c("9007199254740993", "9007199254740994", "9007199254740995"))
  # One long whole number is enough, whatever stands beside it.
  expect_identical(fx$mixed, c("123456789012345671", "1.5", "2"))
  # R reads a hexadecimal number too.
  expect_identical(fx$hex_key, c("0x1FFFFFFFFFFFFFF1", NA, "0x1FFFFFFFFFFFFFF2"))
  # A decimal of 17 digits, as Python writes one, and a whole number below the
  # limit stay numbers.
  expect_equal(fx$score, c(0.12345678901234568, 0.30000000000000004, NA))
  expect_identical(fx$sample, c(85000000001, NA, 85000000003))
  expect_identical(fx$short_key, c(1000000000000001, NA, 1000000000000002))
  # A second trip changes nothing.
  path <- withr::local_tempfile(fileext = ".csv")
  write_scopus_records(fx, path)
  back <- read_scopus_records(path)
  expect_identical(back[setdiff(names(back), "score")], fx[setdiff(names(fx), "score")])
  expect_equal(back$score, fx$score)
})

test_that("only a whole number of 2^53 or more counts as a long one", {
  expect_false(scopus_long_number(c("9007199254740991", "-9007199254740991", NA)))
  expect_true(scopus_long_number("9007199254740993"))
  expect_true(scopus_long_number(c("1", " -9007199254740993 ")))
  expect_false(scopus_long_number(c("1e300", "9007199254740993.5", "id 9007199254740993")))
  expect_true(scopus_long_number("0x20000000000000"))
  expect_false(scopus_long_number(c("0x1FFFFFFFFFFFFF", "0x1A")))
  expect_false(scopus_long_number(c(NA, NA)))
  expect_false(scopus_long_number(character()))
})

test_that("a number after a wide space reads as text", {
  # as.numeric() gives NA for such a value, and type.convert() leaves it as text.
  path <- withr::local_tempfile(fileext = ".csv")
  for (space in c("\u{2003}", "\u{3000}", "\u{a0}")) {
    writeLines(enc2utf8(c("doi,key", paste0("10.1/a,", space, "5"), "10.1/b,6")), path,
               useBytes = TRUE)
    expect_no_warning(back <- read_scopus_records(path))
    expect_identical(back$key, c(paste0(space, "5"), "6"))
  }
})

test_that("a whole number of 16 digits is written in full", {
  # write.csv() gives 15 significant digits, and so 1e+15 for the first two.
  recs <- example_records[1:4, ]
  recs$key <- c(1000000000000001, 1000000000000002, 100000.5, NA)
  recs$score <- c(1e5, 1e+20, 1/3, NaN)
  path <- withr::local_tempfile(fileext = ".csv")
  write_scopus_records(recs, path)
  expect_identical(read_scopus_records(path)$key, recs$key)
  # A column without such a number is as write.csv() writes it.
  plain <- withr::local_tempfile(fileext = ".csv")
  utils::write.csv(as.data.frame(recs["score"]), plain, row.names = FALSE)
  raw <- utils::read.csv(path, colClasses = "character")
  expect_identical(raw$score, utils::read.csv(plain, colClasses = "character")$score)
})

test_that("a CSV that is not UTF-8 is refused before anything is read from it", {
  # Such a file read without a message and left invalid text in the titles, on
  # which an export then stopped with an untyped error, or it stopped the
  # reader itself with one.
  path <- withr::local_tempfile(fileext = ".csv")
  save_as <- function(text, encoding, mark = raw()) {
    writeBin(c(mark, iconv(text, "UTF-8", encoding, toRaw = TRUE)[[1L]]), path)
  }
  refused <- function() {
    expect_error(read_scopus_records(path), class = "scopus_error_bad_input", fixed = TRUE,
                 regexp = "The file must be encoded as UTF-8.")
  }
  # An accented letter in a title, in a column's name and at the start of a
  # note, and the quotation marks of a Windows encoding.
  save_as("doi,title\n10.1/a,Müller title\n", "latin1")
  refused()
  save_as("doi,title,Präferenz\n10.1/a,A,1\n", "latin1")
  refused()
  save_as("doi,title,note\n10.1/a,A,été\n", "latin1")
  refused()
  save_as("doi,title,note\n10.1/a,A,‘maybe’\n", "CP1252")
  refused()
  save_as("doi,title\n10.1/a,A\n", "UTF-16LE", mark = as.raw(c(0xff, 0xfe)))
  refused()
  withr::with_locale(c(LC_CTYPE = "C"), refused())
  # Under this option, R converts what a text connection reads, and stops at the
  # first invalid byte with a warning alone.
  save_as("doi,title\n10.1/a,A\n10.1/b,Müller\n10.1/c,C\n", "latin1")
  withr::with_options(list(encoding = "UTF-8"), refused())
  # A null byte does not hide the rest of its line.
  writeBin(c(charToRaw("doi,title\n10.1/a,A"), as.raw(c(0x00, 0xfc)), charToRaw("\n")), path)
  refused()
  # The same text saved as UTF-8 reads.
  save_as("doi,title,note\n10.1/a,Müller title,été\n", "UTF-8")
  back <- read_scopus_records(path)
  expect_identical(back$title, "Müller title")
  expect_identical(back$note, "été")
})
