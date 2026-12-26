count_matches <- function(pattern, x) {
  m <- gregexpr(pattern, x, fixed = TRUE)[[1]]
  if (length(m) == 1L && m[1] == -1L) 0L else length(m)
}

test_that("as_bibtex emits one @article entry per record with core fields", {
  bib <- as_bibtex(example_records)
  expect_type(bib, "character")
  expect_length(bib, 1L)
  expect_equal(count_matches("@article{", bib), nrow(example_records))
  expect_true(grepl("title = {", bib, fixed = TRUE))
  expect_true(grepl("author = {", bib, fixed = TRUE))
  expect_true(grepl("doi = {", bib, fixed = TRUE))
  # Each entry closes its brace.
  expect_equal(count_matches("\n}", bib), nrow(example_records))
})

test_that("as_ris emits a JOUR record per row, terminated with ER", {
  ris <- as_ris(example_records)
  expect_equal(count_matches("TY  - JOUR", ris), nrow(example_records))
  expect_equal(count_matches("ER  - ", ris), nrow(example_records))
  expect_true(grepl("AU  - ", ris, fixed = TRUE))
  expect_true(grepl("DO  - ", ris, fixed = TRUE))
})

test_that("BibTeX escapes special characters and splits authors", {
  # dc:creator is the first author alone. The list comes from the COMPLETE
  # view's author array.
  recs <- scopus_records(list(entry = list(
    list(`dc:title` = "Cost & benefit: 50% of $x",
         `dc:creator` = "Smith J.",
         author = list(list(surname = "Smith", `given-name` = "J."),
                       list(surname = "Doe", `given-name` = "A.")),
         `prism:coverDate` = "2021-01-01")
  )), view = "COMPLETE")
  bib <- as_bibtex(recs)
  expect_true(grepl("Cost \\& benefit: 50\\% of \\$x", bib, fixed = TRUE))
  expect_true(grepl("Smith, J. and Doe, A.", bib, fixed = TRUE))
  # Key is derived from first-author surname + year.
  expect_true(grepl("@article{smith2021,", bib, fixed = TRUE))
})

test_that("RIS gives each author of a COMPLETE record a line of its own", {
  fx <- complete_authors_fixture()
  ris <- as_ris(scopus_records(list(entry = list(fx$entry)), view = "COMPLETE"))
  expect_true(grepl(
    "AU  - Cong, Le\nAU  - Zhang, Feng\nAU  - Doudna, Jennifer A.\n", ris, fixed = TRUE
  ))
})

test_that("authors joined by a bare semicolon are split, as the Python twin splits them", {
  # scopusflow-py 0.3.0 joined a COMPLETE record's authors with ";" alone, and
  # its exports split at the semicolon with or without the space. Split at "; "
  # only, such a set read back here went to BibTeX and RIS as one author.
  recs <- scopus_records(list(entry = list(
    list(`dc:title` = "T", `dc:creator` = "Smith J.;Doe A.",
         `prism:coverDate` = "2021-01-01")
  )))
  expect_match(as_bibtex(recs), "author = {Smith, J. and Doe, A.},", fixed = TRUE)
  expect_match(as_ris(recs), "AU  - Smith, J.\nAU  - Doe, A.\n", fixed = TRUE)
  expect_identical(as_bibliometrix(recs)$AU, "SMITH J;DOE A")
})

test_that("files are written as UTF-8 in a non-UTF-8 locale", {
  # In a C or single-byte locale R spelt each character the locale cannot
  # encode as the text <U+00ED>, so a reference manager was handed misspelt
  # names, and the search record a misspelt query.
  withr::local_locale(c(LC_CTYPE = "C"))
  recs <- scopus_records(list(entry = list(
    list(`dc:creator` = "A.I. Mtz-Enríquez",
         `dc:title` = "Graphene – a study",
         `prism:coverDate` = "2021-01-01")
  )), query = "TITLE(grafeno eléctrico)")
  name <- charToRaw(enc2utf8("Mtz-Enríquez"))
  written <- function(path) readBin(path, "raw", file.size(path))
  bib <- withr::local_tempfile(fileext = ".bib")
  as_bibtex(recs, file = bib)
  ris <- withr::local_tempfile(fileext = ".ris")
  as_ris(recs, file = ris)
  report <- withr::local_tempfile(fileext = ".md")
  scopus_search_report(recs, file = report)
  for (path in c(bib, ris)) {
    expect_false(grepl("<U+", rawToChar(written(path)), fixed = TRUE), label = path)
    expect_true(grepRaw(name, written(path), fixed = TRUE) > 0L, label = path)
  }
  expect_false(grepl("<U+", rawToChar(written(report)), fixed = TRUE))
  expect_true(grepRaw(charToRaw(enc2utf8("eléctrico")), written(report),
                      fixed = TRUE) > 0L)
})

test_that("missing fields are skipped, not emitted as NA", {
  recs <- scopus_records(list(entry = list(
    list(`dc:title` = "Untitled with no doi")
  )))
  bib <- as_bibtex(recs)
  ris <- as_ris(recs)
  expect_false(grepl("NA", bib, fixed = TRUE))
  expect_false(grepl("doi = {", bib, fixed = TRUE))
  expect_false(grepl("DO  - ", ris, fixed = TRUE))
})

test_that("file= writes and returns invisibly", {
  path <- file.path(tempdir(), "refs.bib")
  res <- withVisible(as_bibtex(example_records, file = path))
  expect_false(res$visible)
  expect_true(file.exists(path))
  expect_match(paste(readLines(path), collapse = "\n"), "@article{", fixed = TRUE)
})

test_that("file exports carry LF line endings on every platform", {
  bib <- withr::local_tempfile(fileext = ".bib")
  as_bibtex(example_records[1:3, ], file = bib)
  expect_false(any(readBin(bib, "raw", file.size(bib)) == as.raw(0x0d)))

  ris <- withr::local_tempfile(fileext = ".ris")
  as_ris(example_records[1:3, ], file = ris)
  expect_false(any(readBin(ris, "raw", file.size(ris)) == as.raw(0x0d)))
})

test_that("export rejects a non-records object", {
  expect_error(as_bibtex(data.frame(a = 1)), class = "scopus_error_bad_input")
  expect_error(as_ris(mtcars), class = "scopus_error_bad_input")
})

test_that("colliding citation keys are disambiguated", {
  recs <- scopus_records(list(entry = list(
    list(`dc:creator` = "Smith J.", `prism:coverDate` = "2021-01-01", `dc:title` = "First"),
    list(`dc:creator` = "Smith K.", `prism:coverDate` = "2021-06-01", `dc:title` = "Second")
  )))
  bib <- as_bibtex(recs)
  expect_true(grepl("@article{smith2021,", bib, fixed = TRUE))
  expect_true(grepl("@article{smith2021a,", bib, fixed = TRUE))
})

test_that("a literal backslash is escaped without mangling its braces", {
  recs <- scopus_records(list(entry = list(list(`dc:title` = "path\\to\\x"))))
  bib <- as_bibtex(recs)
  expect_true(grepl("\\textbackslash{}", bib, fixed = TRUE))
  expect_false(grepl("textbackslash\\{", bib, fixed = TRUE))
})

# The name and export fixtures are shared byte for byte with the Python suite,
# so both twins write the same names, titles and RIS tags.
author_names_fixture <- function() {
  jsonlite::fromJSON(test_path("fixtures", "author-names.json"), simplifyVector = FALSE)
}

# A record set of one record per name, each name its record's only author.
records_with_authors <- function(authors) {
  scopusflow:::scopus_coerce_records(
    data.frame(authors = authors, stringsAsFactors = FALSE)
  )
}

test_that("RIS writes each name in the shared fixture's RIS form", {
  cases <- author_names_fixture()$cases
  expect_gt(length(cases), 20L)
  inputs <- vapply(cases, function(case) case$input, character(1))
  entries <- strsplit(as_ris(records_with_authors(inputs)), "\n\n", fixed = TRUE)[[1]]
  for (i in seq_along(cases)) {
    expect_match(entries[i], paste0("\nAU  - ", cases[[i]]$ris, "\n"),
                 fixed = TRUE, label = cases[[i]]$input)
  }
})

test_that("BibTeX writes each name in the shared fixture's BibTeX form", {
  cases <- author_names_fixture()$cases
  inputs <- vapply(cases, function(case) case$input, character(1))
  entries <- strsplit(as_bibtex(records_with_authors(inputs)), "\n\n", fixed = TRUE)[[1]]
  for (i in seq_along(cases)) {
    expect_match(entries[i], paste0("\n  author = {", cases[[i]]$bibtex, "},\n"),
                 fixed = TRUE, label = cases[[i]]$input)
  }
})

test_that("the authors column and the citation keys are left as Scopus sent them", {
  recs <- records_with_authors(c("Zhang F.", "Kitchin J.R."))
  bib <- as_bibtex(recs)
  expect_identical(recs$authors, c("Zhang F.", "Kitchin J.R."))
  expect_match(bib, "@article{zhang,", fixed = TRUE)
  expect_match(bib, "@article{kitchin,", fixed = TRUE)
})

test_that("BibTeX titles protect words with capitals after their first letter", {
  recs <- scopusflow:::scopus_coerce_records(data.frame(
    title = "Bayesian (DNA) and mRNA: R&D on CRISPR-Cas9 in the U.S. and 5G",
    stringsAsFactors = FALSE
  ))
  expect_match(
    as_bibtex(recs),
    "title = {Bayesian ({DNA}) and {mRNA}: {R\\&D} on {CRISPR-Cas9} in the {U.S}. and {5G}},",
    fixed = TRUE
  )
  # RIS titles are plain text and stay as they are.
  expect_match(
    as_ris(recs),
    "TI  - Bayesian (DNA) and mRNA: R&D on CRISPR-Cas9 in the U.S. and 5G\n",
    fixed = TRUE
  )
})

test_that("a title word opening with an escape is braced twice", {
  # BibTeX reads a brace group that opens with a backslash as a special
  # character and lower-cases the letters inside it, so `{\#MeToo}` would
  # still print as "#metoo".
  recs <- scopusflow:::scopus_coerce_records(data.frame(
    title = "#MeToo, ~ABC and DNA in #science",
    stringsAsFactors = FALSE
  ))
  expect_match(
    as_bibtex(recs),
    "title = {{{\\#MeToo}}, {{\\textasciitilde{}ABC}} and {DNA} in \\#science},",
    fixed = TRUE
  )
})

test_that("RIS files the source under T2 and names the database and the EID", {
  recs <- scopus_records(list(entry = list(list(
    `dc:identifier` = "SCOPUS_ID:85000000201",
    `dc:title` = "A record",
    `prism:publicationName` = "Journal of Mocking"
  ))))
  ris <- as_ris(recs)
  expect_match(ris, "\nT2  - Journal of Mocking\n", fixed = TRUE)
  expect_false(grepl("JO  - ", ris, fixed = TRUE))
  expect_match(ris, "\nAN  - 2-s2.0-85000000201\n", fixed = TRUE)
  expect_match(ris, "\nDB  - Scopus\n", fixed = TRUE)
  # With no identifier there is no accession number to give.
  ris <- as_ris(scopus_records(list(entry = list(list(`dc:title` = "No identifier")))))
  expect_false(grepl("AN  - ", ris, fixed = TRUE))
  expect_match(ris, "\nDB  - Scopus\n", fixed = TRUE)
})

test_that("the export fixture renders to the shared BibTeX and RIS goldens", {
  # The goldens were written by hand from the rules above, not generated by
  # either twin, and both suites compare against the same bytes. The fixture
  # and the goldens hold non-ASCII names, which read.csv() and the file writer
  # handle in the session's native encoding.
  skip_if_not(l10n_info()[["UTF-8"]], "the session's locale is not UTF-8")
  recs <- read_scopus_records(test_path("fixtures", "export-fixture.csv"))
  expect_identical(nrow(recs), 6L)
  for (ext in c("bib", "ris")) {
    golden <- test_path("fixtures", paste0("export-fixture.", ext))
    out <- withr::local_tempfile(fileext = paste0(".", ext))
    if (ext == "bib") as_bibtex(recs, file = out) else as_ris(recs, file = out)
    expect_identical(
      readBin(out, "raw", file.size(out)),
      readBin(golden, "raw", file.size(golden)),
      label = paste("the", ext, "export of the fixture")
    )
  }
})

# A record set built from columns, as read back from a CSV file, so the
# extended columns can be set directly.
typed_records <- function(...) {
  scopusflow:::scopus_coerce_records(data.frame(..., stringsAsFactors = FALSE))
}

# The first line of each RIS entry, and the entry type of each BibTeX entry.
ris_types <- function(ris) {
  vapply(strsplit(ris, "\n\n", fixed = TRUE)[[1]], function(e) {
    strsplit(e, "\n", fixed = TRUE)[[1]][1]
  }, character(1), USE.NAMES = FALSE)
}
bibtex_types <- function(bib) {
  regmatches(bib, gregexpr("(?m)^@[a-z]+", bib, perl = TRUE))[[1]]
}

test_that("RIS and BibTeX type each record by its 'Scopus' document type", {
  recs <- typed_records(
    title = paste("Record", 1:8),
    publication = "Mock Source",
    doc_type = c("ar", "cp", "cr", "ch", "bk", "re", "er", NA),
    source_type = c("Journal", "Conference Proceeding", "Conference Proceeding",
                    "Book", "Book Series", "Journal", "Journal", NA)
  )
  expect_identical(
    ris_types(as_ris(recs)),
    paste0("TY  - ", c("JOUR", "CPAPER", "CONF", "CHAP", "BOOK", "JOUR", "JOUR", "JOUR"))
  )
  expect_identical(
    bibtex_types(as_bibtex(recs)),
    paste0("@", c("article", "inproceedings", "inproceedings", "incollection",
                  "book", "article", "article", "article"))
  )
  # A set retrieved with the core fields has no document type, and every
  # record stays a journal article, as before.
  expect_identical(unique(ris_types(as_ris(example_records))), "TY  - JOUR")
})

test_that("each entry type carries the source where reference managers read it", {
  recs <- typed_records(
    title = paste("Record", 1:5),
    publication = c("Journal of Mocking", "Proceedings of the IEEE Mock Forum",
                    "Handbook of Mocking", "Lecture Notes in Mocking", "Record 5"),
    doc_type = c("ar", "cp", "ch", "bk", "bk"),
    source_type = c("Journal", "Conference Proceeding", "Book", "Book Series", "Book")
  )
  bib <- strsplit(as_bibtex(recs), "\n\n", fixed = TRUE)[[1]]
  expect_match(bib[1], "\n  journal = {Journal of Mocking},\n", fixed = TRUE)
  # booktitle is protected as the title is, so a style keeps IEEE in capitals.
  expect_match(bib[2], "\n  booktitle = {Proceedings of the {IEEE} Mock Forum},\n", fixed = TRUE)
  expect_match(bib[3], "\n  booktitle = {Handbook of Mocking},\n", fixed = TRUE)
  expect_match(bib[4], "\n  series = {Lecture Notes in Mocking},\n", fixed = TRUE)
  # A book that is no series' volume is its own source, so it names none.
  expect_false(grepl("journal|booktitle|series", bib[5]))
  expect_false(any(grepl("journal = ", bib[2:5], fixed = TRUE)))

  ris <- strsplit(as_ris(recs), "\n\n", fixed = TRUE)[[1]]
  expect_true(all(grepl("\nT2  - ", ris[1:4], fixed = TRUE)))
  # Zotero reads T2 as a book's series, so a standalone book has no T2.
  expect_false(grepl("T2  - ", ris[5], fixed = TRUE))
})

test_that("RIS and BibTeX carry the abstract, keywords, volume, issue, pages and ISSN", {
  fx <- extended_fixture()
  recs <- scopus_records(list(entry = list(fx$complete)), view = "COMPLETE",
                         fields = "extended")
  ris <- as_ris(recs)
  for (line in c("VL  - 12", "IS  - 3", "SP  - 101", "EP  - 117",
                 "SN  - 00368075", paste("AB  -", fx$complete$`dc:description`),
                 "KW  - screening", "KW  - document types", "M3  - Article")) {
    expect_match(ris, paste0("\n", line, "\n"), fixed = TRUE, label = line)
  }
  bib <- as_bibtex(recs)
  for (field in c("volume = {12}", "number = {3}", "pages = {101--117}",
                  "issn = {00368075}",
                  paste0("abstract = {", fx$complete$`dc:description`, "}"),
                  "keywords = {screening, document types}")) {
    expect_match(bib, paste0("\n  ", field, ",\n"), fixed = TRUE, label = field)
  }
})

test_that("absent values are left out, never invented", {
  fx <- extended_fixture()
  # The STANDARD view sends no abstract and no keywords.
  recs <- scopus_records(list(entry = list(fx$standard)), fields = "extended")
  ris <- as_ris(recs)
  bib <- as_bibtex(recs)
  expect_false(grepl("AB  - |KW  - ", ris))
  expect_false(grepl("abstract = |keywords = ", bib))
  # A page that is no range is a start page with no end page.
  recs <- typed_records(title = c("Single page", "No pages"),
                        doc_type = "ar", pages = c("e0123456", NA))
  ris <- strsplit(as_ris(recs), "\n\n", fixed = TRUE)[[1]]
  expect_match(ris[1], "\nSP  - e0123456\n", fixed = TRUE)
  expect_false(grepl("EP  - ", ris[1], fixed = TRUE))
  expect_false(grepl("SP  - |EP  - |VL  - |IS  - |SN  - |M3  - ", ris[2]))
  bib <- strsplit(as_bibtex(recs), "\n\n", fixed = TRUE)[[1]]
  expect_match(bib[1], "\n  pages = {e0123456},\n", fixed = TRUE)
  expect_false(grepl("pages = ", bib[2], fixed = TRUE))
})

test_that("keywords split at the Search API's bars and at the semicolons scopus_abstract() joins with", {
  recs <- typed_records(
    title = c("From a search", "From Abstract Retrieval"),
    authkeywords = c("CRISPR | Cas9", "graphene; supercapacitor")
  )
  ris <- strsplit(as_ris(recs), "\n\n", fixed = TRUE)[[1]]
  expect_match(ris[1], "\nKW  - CRISPR\nKW  - Cas9\n", fixed = TRUE)
  expect_match(ris[2], "\nKW  - graphene\nKW  - supercapacitor\n", fixed = TRUE)
  bib <- strsplit(as_bibtex(recs), "\n\n", fixed = TRUE)[[1]]
  expect_match(bib[1], "\n  keywords = {CRISPR, Cas9},\n", fixed = TRUE)
  expect_match(bib[2], "\n  keywords = {graphene, supercapacitor},\n", fixed = TRUE)
})

test_that("the typed export fixture renders to the shared BibTeX and RIS goldens", {
  # As for the six-record fixture above, the goldens were written by hand and
  # both suites compare against the same bytes. The fixture is ASCII, so it
  # reads the same in every locale.
  recs <- read_scopus_records(test_path("fixtures", "export-fixture-typed.csv"))
  expect_identical(nrow(recs), 8L)
  for (ext in c("bib", "ris")) {
    golden <- test_path("fixtures", paste0("export-fixture-typed.", ext))
    out <- withr::local_tempfile(fileext = paste0(".", ext))
    if (ext == "bib") as_bibtex(recs, file = out) else as_ris(recs, file = out)
    expect_identical(
      readBin(out, "raw", file.size(out)),
      readBin(golden, "raw", file.size(golden)),
      label = paste("the", ext, "export of the typed fixture")
    )
  }
})

test_that("embedded newlines are folded so RIS stays line-structured", {
  recs <- scopus_records(list(entry = list(
    list(`dc:title` = "Line one\nLine two", `dc:creator` = "Smith J.")
  )))
  ris <- as_ris(recs)
  expect_true(grepl("TI  - Line one Line two", ris, fixed = TRUE))
  expect_false(grepl("\nLine two", ris, fixed = TRUE))
})

# Read a BibTeX file as BibTeX does: a value runs to the brace that closes it,
# and a backslash before a brace changes nothing. Returns one list per entry,
# with its key and fields, and stops at the first thing that is not BibTeX.
parse_bibtex <- function(bib) {
  chars <- strsplit(bib, "", fixed = TRUE)[[1]]
  pos <- 1L
  read <- function(pattern) {
    rest <- paste(chars[seq(pos, length(chars))], collapse = "")
    m <- regmatches(rest, regexpr(paste0("^", pattern), rest, perl = TRUE))
    if (length(m) == 0L) stop("not BibTeX: ", substr(rest, 1L, 60L), call. = FALSE)
    pos <<- pos + nchar(m)
    m
  }
  entries <- list()
  while (pos <= length(chars)) {
    head <- read("\\s*@[a-z]+\\{[A-Za-z0-9]+,\\s*")
    fields <- character()
    while (chars[pos] != "}") {
      name <- sub(" = \\{$", "", read("[a-z]+ = \\{"))
      depth <- cumsum((chars == "{") - (chars == "}"))
      end <- which(depth < depth[pos - 1L] & seq_along(chars) >= pos)[1]
      if (is.na(end)) stop("not BibTeX: `", name, "` is left open", call. = FALSE)
      fields[[name]] <- paste(chars[seq_len(end - pos) + pos - 1L], collapse = "")
      pos <- end + 1L
      read(",\\s*")
    }
    read("\\}\\s*")
    entries <- c(entries, list(list(key = sub(".*\\{(.*),\\s*$", "\\1", head),
                                    fields = fields)))
  }
  entries
}

bibtex_fields_fixture <- function() {
  jsonlite::fromJSON(test_path("fixtures", "bibtex-fields.json"), simplifyVector = FALSE)
}

records_of <- function(...) {
  scopusflow:::scopus_coerce_records(data.frame(..., stringsAsFactors = FALSE))
}

test_that("a brace left unpaired in a title does not break the entry", {
  # Escaped as "\{", the brace still opens a group for BibTeX, which then loses
  # the fields after the title, and biber stops at the file.
  cases <- bibtex_fields_fixture()$titles
  recs <- records_of(title = vapply(cases, function(case) case$title, character(1)),
                     year = 2020L, publication = "J")
  entries <- parse_bibtex(as_bibtex(recs))
  expect_length(entries, length(cases))
  for (i in seq_along(cases)) {
    expect_identical(entries[[i]]$fields, c(title = cases[[i]]$bibtex, journal = "J",
                                            year = "2020"))
  }
})

test_that("any title, abstract, author, source or keyword gives an entry BibTeX reads", {
  alphabet <- c("{", "}", "\\", "%", "$", "#", "&", "_", "~", "^", "\"", "@", ",", "=",
                ";", "|", "(", ")", ".", " ", " ", "a", "DNA", "and", "\n", "\u00a0", "\u00e9")
  text <- function(n) {
    vapply(seq_len(n), function(i) {
      paste(sample(alphabet, sample(12L, 1L), replace = TRUE), collapse = "")
    }, character(1))
  }
  recs <- withr::with_seed(20, records_of(
    title = text(150), abstract = text(150), authors = text(150), publication = text(150),
    authkeywords = text(150), doi = text(150), scopus_id = as.character(1:150)
  ))
  entries <- parse_bibtex(as_bibtex(recs))
  expect_identical(vapply(entries, function(e) e$fields[["note"]], character(1)),
                   paste("Scopus ID:", 1:150))
  expect_identical(anyDuplicated(vapply(entries, `[[`, character(1), "key")), 0L)
  # LaTeX does not count an escaped brace, and the rest must pair up for it too.
  values <- unlist(lapply(entries, function(e) e$fields[names(e$fields) != "doi"]))
  plain <- strsplit(gsub("\\\\[{}]", "", values, perl = TRUE), "", fixed = TRUE)
  expect_true(all(vapply(plain, scopusflow:::scopus_braces_pair_up, logical(1))))
})

test_that("the BibTeX doi field holds the DOI unescaped", {
  # biblatex prints the field literally, so "\_" would put a backslash in it.
  cases <- bibtex_fields_fixture()$dois
  recs <- records_of(doi = vapply(cases, function(case) case$doi, character(1)))
  entries <- parse_bibtex(as_bibtex(recs))
  expect_identical(vapply(entries, function(e) e$fields[["doi"]], character(1)),
                   vapply(cases, function(case) case$bibtex, character(1)))
})

test_that("citation keys differ even when no year ends them, and a key that did not clash stays", {
  # "smitha", suffixed from "smith", is also the key a record by Smitha takes.
  for (case in bibtex_fields_fixture()$keys) {
    entries <- parse_bibtex(as_bibtex(records_of(authors = unlist(case$authors))))
    expect_identical(vapply(entries, `[[`, character(1), "key"), unlist(case$keys))
  }
  # Past the alphabet the suffix is a number.
  keys <- scopusflow:::scopus_disambiguate(rep("li2020", 28L))
  expect_identical(keys[c(1L, 2L, 27L, 28L)], c("li2020", "li2020a", "li2020z", "li202027"))
  expect_identical(scopusflow:::scopus_disambiguate(character()), character())
})

test_that("white space of any kind is folded and trimmed, as the Python twin does", {
  # "[[:space:]]" misses the no-break space on Windows.
  recs <- records_of(title = "A\u00a0DNA study", authors = "Li\u00a0X.;\u00a0Ono\u00a0Y.",
                     doi = "10.1/a\u00a0", publication = "\u00a0", scopus_id = "1\u00a0")
  expect_identical(parse_bibtex(as_bibtex(recs))[[1]]$fields, c(
    author = "Li, X. and Ono, Y.", title = "A {DNA} study", doi = "10.1/a",
    note = "Scopus ID: 1"
  ))
  expect_identical(as_ris(recs), paste(
    "TY  - JOUR", "TI  - A DNA study", "AU  - Li, X.", "AU  - Ono, Y.", "DO  - 10.1/a",
    "AN  - 2-s2.0-1", "DB  - Scopus", "N1  - Scopus ID: 1", "ER  - ", sep = "\n"
  ))
})

test_that("a record with nothing to export still gives an entry BibTeX reads", {
  expect_identical(parse_bibtex(as_bibtex(records_of(doi = NA)))[[1]]$fields, character())
})

test_that("an empty `file` path is refused", {
  for (export in list(as_bibtex, as_ris)) {
    expect_error(export(example_records, file = ""), class = "scopus_error_bad_input",
                 regexp = "`file` must be `NULL` or a single non-empty path.", fixed = TRUE)
  }
})
