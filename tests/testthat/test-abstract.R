test_that("scopus_abstract returns the abstract and core metadata", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_abstract(list(
      `dc:identifier` = "SCOPUS_ID:85000000001",
      `prism:doi` = "10.5555/sf.example.0001",
      `dc:title` = "Genome editing with CRISPR-Cas9",
      `dc:description` = "We review the principles and applications of CRISPR-Cas9.",
      `prism:publicationName` = "Nature",
      `prism:coverDate` = "2019-04-12",
      `citedby-count` = "540"
    ))
  })
  ab <- scopus_abstract("10.5555/sf.example.0001")
  expect_s3_class(ab, "scopus_abstracts")
  expect_equal(nrow(ab), 1L)
  expect_equal(ab$doi, "10.5555/sf.example.0001")
  expect_equal(ab$scopus_id, "85000000001")
  expect_match(ab$abstract, "CRISPR")
  expect_equal(ab$year, 2019L)
  expect_equal(ab$citations, 540L)
})

test_that("scopus_abstract accepts several ids and a Scopus-id lookup", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_abstract(list(`dc:title` = "A record", `prism:doi` = "10.1/a"))
  })
  ab <- scopus_abstract(c("85000000001", "SCOPUS_ID:85000000002"), by = "scopus_id")
  expect_equal(nrow(ab), 2L)
  expect_equal(ab$id, c("85000000001", "85000000002")) # prefix stripped
})

test_that("an identifier that cannot be retrieved yields an NA row with a warning", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) mock_json_response(list(), status = 404L))
  expect_warning(ab <- scopus_abstract("10.1/missing"))
  expect_equal(nrow(ab), 1L)
  expect_equal(ab$id, "10.1/missing")
  expect_true(is.na(ab$title))
})

test_that("scopus_abstract validates its input", {
  local_scopus_test_env()
  expect_error(scopus_abstract(character(0)), class = "scopus_error_bad_input")
  expect_error(scopus_abstract(c("x", NA)), class = "scopus_error_bad_input")
  expect_error(scopus_abstract("x", by = "isbn"))
})

test_that("scopus_abstract aborts clearly when no key is configured", {
  withr::local_options(scopusflow.api_key = NULL)
  withr::local_envvar(SCOPUS_API_KEY = "")
  # A missing key must abort once, not degrade into a tibble of NA rows.
  expect_error(scopus_abstract(c("10.1/a", "10.1/b")), class = "scopus_error_no_key")
})

test_that("scopus_abstract refuses a non-Elsevier endpoint once, before any request", {
  local_scopus_test_env()
  withr::local_options(scopusflow.abstract_url = "https://evil.example/content/abstract")
  requests <- 0L
  httr2::local_mocked_responses(function(req) {
    requests <<- requests + 1L
    mock_abstract(list(`dc:title` = "A record"))
  })
  # Caught per identifier, the refusal would become a tibble of NA rows.
  expect_error(scopus_abstract(c("10.1/a", "10.1/b")), class = "scopus_error_bad_input")
  expect_equal(requests, 0L)
})

test_that("a malformed 200 body yields an NA row, not a lost batch", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    httr2::response(
      status_code = 200L,
      headers = list(`Content-Type` = "application/json"),
      body = charToRaw("<not json>")
    )
  })
  expect_warning(ab <- scopus_abstract("10.1/x"))
  expect_equal(nrow(ab), 1L)
  expect_true(is.na(ab$title))
})

test_that("scopus_abstract keeps the identifier's slashes and escapes the rest of its path", {
  # A DOI can hold '/', brackets and, rarely, '?', '#' or a space. Its slashes
  # must stay path separators, and '?', '#' and a space must stay
  # percent-encoded, or the path would end early or break. Brackets may reach
  # the URL encoded or literal: RFC 3986 allows them in a path, and httr2 may
  # rewrite '%28' as '(' when it rebuilds the URL with the system's libcurl.
  # From httr2 1.1, adding the view to the query rebuilds the URL: the path is
  # decoded and encoded again, which turns '%2F' into '/'. view = NULL adds no
  # query, so that request shows the package's own encoding with any httr2.
  local_scopus_test_env()
  seen <- character()
  httr2::local_mocked_responses(function(req) {
    seen <<- c(seen, req$url)
    mock_abstract(list(`dc:title` = "x"))
  })
  prefix <- "https://api.elsevier.com/content/abstract/doi/"
  check_url <- function(url, id, query) {
    expect_true(startsWith(url, prefix), info = url)
    expect_false(grepl("[ #]", url), info = url)
    # The path ends at the first '?', so the rest must be the query alone.
    expect_identical(sub("^[^?]*", "", url), query, info = url)
    path <- sub("[?].*$", "", substring(url, nchar(prefix) + 1L))
    segments <- strsplit(path, "/", fixed = TRUE)[[1]]
    expect_identical(
      vapply(segments, utils::URLdecode, character(1), USE.NAMES = FALSE),
      strsplit(id, "/", fixed = TRUE)[[1]],
      info = url
    )
  }
  for (id in c("10.1002/(SICI)1099", "10.1000/a b?c#d/e")) {
    seen <- character()
    scopus_abstract(id, by = "doi")
    scopus_abstract(id, by = "doi", view = NULL)
    expect_length(seen, 2L)
    check_url(seen[[1]], id, "?view=META_ABS")
    check_url(seen[[2]], id, "")
  }
})

test_that("the default request names view META_ABS, and view = NULL sends none", {
  # Elsevier documents META, a view without the abstract, as the one it serves
  # when a request names none, so the default names the view that carries it.
  local_scopus_test_env()
  seen <- character()
  httr2::local_mocked_responses(function(req) {
    seen <<- c(seen, req$url)
    mock_abstract(list(`prism:doi` = "10.1/x", `dc:description` = "An abstract."))
  })
  ab <- scopus_abstract("10.1/x")
  expect_equal(httr2::url_parse(seen[1])$query, list(view = "META_ABS"))
  expect_equal(ab$abstract, "An abstract.")

  scopus_abstract("10.1/x", view = NULL)
  expect_null(httr2::url_parse(seen[2])$query)
})

test_that("default-view checkpoints are keyed META_ABS, and 0.4.0's still serve view = NULL", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_abstract(list(`prism:doi` = "10.1/a", `dc:title` = "Fetched"))
  })
  # A checkpoint as 0.4.0 wrote it for a call that named no view.
  legacy <- scopusflow:::scopus_abstract_row("10.1/a", list(`dc:title` = "Cached by 0.4.0"))
  saveRDS(legacy, file.path(cache, "id-default-none-10_1_a.rds"))

  ab <- scopus_abstract("10.1/a", cache_dir = cache)
  expect_equal(ab$title, "Fetched")
  expect_equal(calls, 1L)
  expect_true(file.exists(file.path(cache, "id-META_ABS-none-10_1_a.rds")))

  old <- scopus_abstract("10.1/a", view = NULL, cache_dir = cache)
  expect_equal(old$title, "Cached by 0.4.0")
  expect_equal(calls, 1L)
})

test_that("without view or include, output columns are exactly as before", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) mock_abstract(list(`prism:doi` = "10.1/x")))
  ab <- scopus_abstract("10.1/x")
  expect_identical(
    names(ab),
    c("id", "scopus_id", "doi", "title", "abstract", "publication", "year", "citations")
  )
})

test_that("view and include are validated", {
  local_scopus_test_env()
  expect_error(scopus_abstract("x", view = "BOGUS"), class = "scopus_error_bad_input")
  expect_error(scopus_abstract("x", include = "wrongthing"), class = "scopus_error_bad_input")
  expect_error(
    scopus_abstract("x", include = "references"),  # no compatible view
    class = "scopus_error_bad_input"
  )
  expect_error(
    scopus_abstract("x", view = "META", include = "references"),
    class = "scopus_error_bad_input"
  )
  # Keywords need FULL: the REF response carries no author keywords, so
  # accepting REF (or the default view) would only yield a silent NA column.
  expect_error(
    scopus_abstract("x", include = "keywords"),
    class = "scopus_error_bad_input"
  )
  expect_error(
    scopus_abstract("x", view = "REF", include = "keywords"),
    class = "scopus_error_bad_input"
  )
})

test_that("include = 'keywords' under FULL view adds a populated authkeywords column", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(
      core = list(`prism:doi` = "10.1/x"),
      authkeywords = list(`author-keyword` = list(
        list(`$` = "graphene"), list(`$` = "supercapacitor")
      ))
    )
  })
  ab <- scopus_abstract("10.1/x", view = "FULL", include = "keywords")
  expect_true("authkeywords" %in% names(ab))
  expect_equal(ab$authkeywords, "graphene; supercapacitor")
})

test_that("a single author-keyword (collapsed to a bare object) still parses", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(
      core = list(`prism:doi` = "10.1/x"),
      authkeywords = list(`author-keyword` = list(`$` = "graphene"))
    )
  })
  ab <- scopus_abstract("10.1/x", view = "FULL", include = "keywords")
  expect_equal(ab$authkeywords, "graphene")
})

test_that("an author-keyword entry without text is not taken for a keyword", {
  # pybliometrics issue #436: Elsevier can send an author-keyword object that
  # carries only its attribute, {"@_fa": "true"}, which gave the keyword "true".
  local_scopus_test_env()
  keywords <- NULL
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(core = list(`prism:doi` = "10.1/x"), authkeywords = keywords)
  })
  keywords <- list(`author-keyword` = list(`@_fa` = "true"))
  ab <- scopus_abstract("10.1/x", view = "FULL", include = "keywords")
  expect_true(is.na(ab$authkeywords))

  keywords <- list(`author-keyword` = list(
    list(`@_fa` = "true", `$` = "graphene"), list(`@_fa` = "true")
  ))
  ab <- scopus_abstract("10.1/x", view = "FULL", include = "keywords")
  expect_equal(ab$authkeywords, "graphene")
})

test_that("include = 'keywords' is NA when the API omits authkeywords", {
  # Reflects a real, observed case: a key entitled for FULL view whose
  # author-keyword field still comes back empty.
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(core = list(`prism:doi` = "10.1/x"))
  })
  ab <- scopus_abstract("10.1/x", view = "FULL", include = "keywords")
  expect_true(is.na(ab$authkeywords))
})

test_that("include = 'index_terms' under FULL reads each idxterms shape of the shared fixture", {
  # The Python suite runs the same cases through pybliometrics' own parser.
  local_scopus_test_env()
  fixture <- idxterms_fixture()
  case <- NULL
  httr2::local_mocked_responses(function(req) mock_abstract_idxterms(case, fixture$doi))
  for (case in fixture$cases) {
    ab <- expect_no_warning(
      scopus_abstract(fixture$doi, view = "FULL", include = "index_terms")
    )
    expect_identical(
      names(ab),
      c("id", "scopus_id", "doi", "title", "abstract", "publication", "year",
        "citations", "idxterms"),
      info = case$name
    )
    expected <- if (is.null(case$expected)) NA_character_ else case$expected
    expect_identical(ab$idxterms, expected, info = case$name)
  }
})

test_that("an index term without text is dropped, not taken for a term", {
  # As for author keywords (pybliometrics issue #436), an entry can carry its
  # attributes alone.
  local_scopus_test_env()
  terms <- NULL
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(core = list(`prism:doi` = "10.1/x"), idxterms = terms)
  })
  terms <- list(mainterm = list(
    list(`$` = "Graphene"), list(`@candidate` = "n"), list(`$` = "")
  ))
  ab <- scopus_abstract("10.1/x", view = "FULL", include = "index_terms")
  expect_identical(ab$idxterms, "Graphene")

  terms <- list(mainterm = list(`@weight` = "a", `@candidate` = "n"))
  ab <- scopus_abstract("10.1/x", view = "FULL", include = "index_terms")
  expect_identical(ab$idxterms, NA_character_)
})

test_that("include = 'index_terms' needs view = 'FULL'", {
  local_scopus_test_env()
  for (view in list("META_ABS", "META", "REF", NULL)) {
    expect_error(
      scopus_abstract("x", view = view, include = "index_terms"),
      class = "scopus_error_bad_input",
      regexp = "index_terms.*FULL"
    )
  }
})

test_that("index terms sit between the author keywords and the references", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(function(req) {
    doi <- mock_request_doi(req)
    if (doi == "10.1/missing") return(mock_json_response(list(), status = 404L))
    mock_abstract_full(
      core = list(`prism:doi` = doi),
      authkeywords = list(`author-keyword` = list(list(`$` = "graphene"))),
      idxterms = list(mainterm = list(list(`$` = "Graphene"), list(`$` = "Electrodes"))),
      refcount = 0
    )
  })
  expect_warning(
    ab <- scopus_abstract(
      c("10.1/x", "10.1/missing"), view = "FULL",
      include = c("references", "index_terms", "keywords"), cache_dir = cache
    ),
    "10.1/missing"
  )
  expect_identical(
    names(ab)[-(1:8)], c("authkeywords", "idxterms", "references")
  )
  expect_identical(ab$idxterms, c("Graphene; Electrodes", NA))
  # The include set is part of the checkpoint's name, sorted.
  expect_identical(
    list.files(cache),
    sprintf("id-FULL-index_terms-keywords-references-%s.rds",
            scopusflow:::scopus_safe_filename("10.1/x"))
  )
})

test_that("include = 'references' under FULL view returns a structured list-column", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(
      core = list(`prism:doi` = "10.1/x", `citedby-count` = "78713"),
      refcount = 2,
      references = list(
        list(
          `@id` = "1",
          `ref-info` = list(
            `ref-title` = list(`ref-titletext` = "ImageNet classification with deep CNNs"),
            `ref-authors` = list(author = list(
              list(`ce:surname` = "Krizhevsky", `ce:initials` = "A.")
            )),
            `ref-sourcetitle` = "Proc. NeurIPS",
            `refd-itemidlist` = list(itemid = list(
              list(`$` = "84878919540", `@idtype` = "SGR"),
              list(`$` = "10.1000/imagenet", `@idtype` = "DOI")
            )),
            `ref-publicationyear` = list(`@first` = "2012")
          )
        ),
        list(
          `@id` = "2",
          `ref-info` = list(
            `ref-title` = list(`ref-titletext` = "A second reference"),
            `ref-sourcetitle` = "Some Journal"
          )
        )
      )
    )
  })
  ab <- scopus_abstract("10.1/x", view = "FULL", include = "references")
  expect_true("references" %in% names(ab))
  refs <- ab$references[[1]]
  expect_equal(nrow(refs), 2L)
  expect_equal(refs$title[1], "ImageNet classification with deep CNNs")
  expect_equal(refs$authors[1], "Krizhevsky, A.")
  expect_equal(refs$source[1], "Proc. NeurIPS")
  expect_equal(refs$doi[1], "10.1000/imagenet")
  expect_equal(refs$id[1], "84878919540")
  expect_equal(refs$year[1], 2012L)
  expect_true(is.na(refs$citedbycount[1]))  # FULL view: citedbycount is REF-only
})

test_that("include = 'references' under REF view uses that view's field names", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_abstract_ref(references = list(
      list(
        `@id` = "1",
        `ref-info` = list(
          `ref-title` = list(`ref-titletext` = "A REF-view reference"),
          `ce:doi` = "10.1000/refview",
          `scopus-id` = "12345",
          `ref-sourcetitle` = "Proc. Something",
          `author-list` = list(author = list(
            list(`ce:surname` = "Doe", `ce:given-name` = "A.")
          )),
          `citedby-count` = "42"
        )
      )
    ), total = 1)
  })
  ab <- scopus_abstract("10.1/x", view = "REF", include = "references")
  refs <- ab$references[[1]]
  expect_equal(nrow(refs), 1L)
  expect_equal(refs$title, "A REF-view reference")
  expect_equal(refs$doi, "10.1000/refview")
  expect_equal(refs$id, "12345")
  expect_equal(refs$authors, "Doe, A.")
  expect_equal(refs$source, "Proc. Something")
  expect_equal(refs$citedbycount, 42L)
})

test_that("a REF reference's title and source are read from REF's own field names", {
  # The REF view names them `title` and `sourcetitle`, where FULL uses
  # `ref-title` and `ref-sourcetitle`, which pybliometrics falls back from.
  # Only the FULL names were read, so both columns were always NA under REF.
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_abstract_ref(references = list(
      list(`@id` = "1", `ref-info` = list(
        title = "Gradient-based learning applied to document recognition",
        sourcetitle = "Proceedings of the IEEE",
        `ce:doi` = "10.1109/5.726791"
      ))
    ), total = 1)
  })
  refs <- scopus_abstract("10.1/x", view = "REF", include = "references")$references[[1]]
  expect_equal(refs$title, "Gradient-based learning applied to document recognition")
  expect_equal(refs$source, "Proceedings of the IEEE")
  expect_equal(refs$doi, "10.1109/5.726791")
})

test_that("scopus_listify wraps a bare object and leaves an array alone", {
  listify <- scopusflow:::scopus_listify
  one <- list(`@id` = "1")
  expect_identical(listify(NULL), list())
  expect_identical(listify(one), list(one))
  expect_identical(listify(list(one, one)), list(one, one))
  expect_identical(listify(list()), list())
  expect_identical(listify(stats::setNames(list(), character())), list())
  expect_identical(listify("text"), "text")
})

test_that("an empty object adds no reference and no author", {
  # An empty JSON object carries no item. Wrapped like a bare object, it would
  # add a reference row of NAs, with a count-mismatch warning, or an author with
  # an empty name.
  local_scopus_test_env()
  empty <- stats::setNames(list(), character())
  references <- empty
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(
      core = list(`prism:doi` = "10.1/x"), refcount = length(references),
      references = references
    )
  })
  ab <- expect_no_warning(scopus_abstract("10.1/x", view = "FULL", include = "references"))
  expect_equal(nrow(ab$references[[1]]), 0L)

  references <- list(list(`@id` = "1", `ref-info` = list(
    `ref-title` = list(`ref-titletext` = "No authors"),
    `ref-authors` = list(author = empty)
  )))
  ab <- scopus_abstract("10.1/x", view = "FULL", include = "references")
  expect_equal(ab$references[[1]]$title, "No authors")
  expect_true(is.na(ab$references[[1]]$authors))
})

# A lone reference, or a reference with a lone author, arrives as a bare object
# (see mock_collapsed_lists()). Each used to abort the whole batch with an
# untyped "subscript out of bounds" error. pybliometrics 4.2 fixed the lone
# reference (its issue #326).
test_that("FULL-view lists collapsed to a bare object parse inside a batch", {
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_collapsed_lists("FULL"))
  ids <- c("10.1/arrays", "10.1/lone-reference", "10.1/lone-author")
  ab <- expect_no_warning(scopus_abstract(ids, view = "FULL", include = "references"))
  expect_equal(ab$doi, ids)
  expect_equal(vapply(ab$references, nrow, integer(1)), c(1L, 1L, 1L))
  expect_equal(ab$references[[1]]$authors, "Doe, A.; Roe, B.")
  expect_equal(ab$references[[2]]$title, "A lone reference")
  expect_equal(ab$references[[2]]$authors, "Doe, A.")
  expect_equal(ab$references[[3]]$title, "A lone author")
  expect_equal(ab$references[[3]]$authors, "Doe, A.")
})

test_that("REF-view lists collapsed to a bare object parse inside a batch", {
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_collapsed_lists("REF"))
  ids <- c("10.1/arrays", "10.1/lone-reference", "10.1/lone-author")
  ab <- expect_no_warning(scopus_abstract(ids, view = "REF", include = "references"))
  expect_equal(ab$id, ids)
  expect_equal(vapply(ab$references, nrow, integer(1)), c(1L, 1L, 1L))
  expect_equal(ab$references[[1]]$authors, "Doe, A.; Roe, B.")
  expect_equal(ab$references[[2]]$title, "A lone reference")
  expect_equal(ab$references[[2]]$authors, "Doe, A.")
  expect_equal(ab$references[[3]]$title, "A lone author")
  expect_equal(ab$references[[3]]$authors, "Doe, A.")
})

test_that("a batch holding a collapsed list completes, and resumes from its checkpoints", {
  # The abort recurred on every resume, spending the request again each time.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  serve <- mock_collapsed_lists("FULL")
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    serve(req)
  })
  ids <- c("10.1/arrays", "10.1/lone-reference", "10.1/lone-author")
  first <- scopus_abstract(ids, view = "FULL", include = "references", cache_dir = cache)
  expect_equal(calls, 3L)
  expect_length(list.files(cache, pattern = "^id-FULL-references-"), 3L)

  again <- scopus_abstract(ids, view = "FULL", include = "references", cache_dir = cache)
  expect_equal(calls, 3L)
  expect_equal(again$references, first$references)
})

test_that("a reference list the parser cannot read costs its own row, not the batch", {
  # Any error while the keywords or references are parsed is raised as a typed
  # condition, which the per-identifier handler turns into an NA row with a
  # warning. Like any failed retrieval, the row is not checkpointed.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  unreadable <- list(list(
    `@id` = "1",
    `ref-info` = list(`ref-authors` = list(author = "Doe"))
  ))
  httr2::local_mocked_responses(function(req) {
    doi <- mock_request_doi(req)
    if (doi == "10.1/bad") {
      return(mock_abstract_full(
        core = list(`prism:doi` = doi), refcount = 1, references = unreadable
      ))
    }
    mock_abstract_full(core = list(`prism:doi` = doi), refcount = 0)
  })
  expect_warning(
    ab <- scopus_abstract(
      c("10.1/bad", "10.1/good"), view = "FULL", include = "references",
      cache_dir = cache
    ),
    "reference list"
  )
  expect_equal(ab$id, c("10.1/bad", "10.1/good"))
  expect_true(is.na(ab$doi[1]))
  expect_equal(ab$doi[2], "10.1/good")
  expect_equal(attr(ab, "n_requests"), 2L)
  expect_length(list.files(cache, pattern = "^id-"), 1L)

  full <- list(item = list(bibrecord = list(tail = list(bibliography = list(
    reference = unreadable
  )))))
  err <- expect_error(
    scopusflow:::scopus_abstract_row(
      "10.1/bad", list(), full = full, view = "FULL", include = "references"
    ),
    class = "scopus_error_malformed"
  )
  expect_s3_class(err, "scopus_error")
  expect_false(is.null(err$parent))
})

test_that("a document with no resolvable references yields a zero-row data frame", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(core = list(`prism:doi` = "10.1/x"), refcount = 0)
  })
  ab <- scopus_abstract("10.1/x", view = "FULL", include = "references")
  refs <- ab$references[[1]]
  expect_s3_class(refs, "data.frame")
  expect_equal(nrow(refs), 0L)
})

test_that("a REF reference list is paged with startref until it is whole", {
  # The API serves REF about 40 references at a time. Only the first page used
  # to be requested, so 103 references came back as 40, with a warning.
  local_scopus_test_env()
  log <- new.env()
  httr2::local_mocked_responses(mock_ref_pages(103L, log = log))
  ab <- expect_no_warning(
    scopus_abstract("10.1/x", view = "REF", include = "references")
  )
  refs <- ab$references[[1]]
  expect_equal(nrow(refs), 103L)
  expect_equal(refs$position, as.character(1:103))
  expect_equal(refs$title[103], "Reference 103")
  expect_equal(attr(ab, "n_requests"), 3L)
  queries <- lapply(log$urls, function(u) httr2::url_parse(u)$query)
  expect_equal(queries[[1]], list(view = "REF"))
  expect_equal(vapply(queries[-1], `[[`, character(1), "startref"), c("41", "81"))
  # pybliometrics found that refcount leads to errors, and the live API
  # rejected refcount = 200, so no page asks for a page size.
  expect_false(any(vapply(queries, function(q) "refcount" %in% names(q), logical(1))))
})

test_that("a list that fits on one REF page costs one request", {
  local_scopus_test_env()
  log <- new.env()
  httr2::local_mocked_responses(mock_ref_pages(40L, log = log))
  ab <- expect_no_warning(
    scopus_abstract("10.1/x", view = "REF", include = "references")
  )
  expect_equal(nrow(ab$references[[1]]), 40L)
  expect_equal(attr(ab, "n_requests"), 1L)
  expect_length(log$urls, 1L)
})

test_that("a server that ignores startref stops after the page that adds nothing", {
  # The count-mismatch warning stays as the backstop: the list is incomplete,
  # and the duplicate page is not appended.
  local_scopus_test_env()
  log <- new.env()
  httr2::local_mocked_responses(mock_ref_pages(103L, ignore_startref = TRUE, log = log))
  expect_warning(
    ab <- scopus_abstract("10.1/x", view = "REF", include = "references"),
    class = "scopus_warning_incomplete_references"
  )
  expect_equal(nrow(ab$references[[1]]), 40L)
  expect_equal(anyDuplicated(ab$references[[1]]$position), 0L)
  expect_equal(attr(ab, "n_requests"), 2L)
})

test_that("references without an @id are not taken twice from a server that ignores startref", {
  # Matched on @id alone, the repeated page would be appended whole, which
  # brings the count up to the reported total and silences the warning.
  local_scopus_test_env()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_abstract_ref(references = lapply(1:40, function(i) {
      list(`ref-info` = list(`ref-title` = list(`ref-titletext` = paste("Reference", i))))
    }), total = 80)
  })
  expect_warning(
    ab <- scopus_abstract("10.1/x", view = "REF", include = "references"),
    class = "scopus_warning_incomplete_references"
  )
  refs <- ab$references[[1]]
  expect_equal(nrow(refs), 40L)
  expect_equal(anyDuplicated(refs$title), 0L)
  expect_equal(calls, 2L)
})

test_that("a zero-based startref cannot loop, and the gap it leaves is warned about", {
  # The Scopus API Guide says startref numbering starts at 0, pybliometrics
  # that it starts at 1. Read as zero-based, startref = 41 skips one reference.
  # Paging stops after ceiling(103 / 40) = 3 pages either way.
  local_scopus_test_env()
  log <- new.env()
  httr2::local_mocked_responses(mock_ref_pages(103L, base = 0L, log = log))
  expect_warning(
    ab <- scopus_abstract("10.1/x", view = "REF", include = "references"),
    class = "scopus_warning_incomplete_references"
  )
  expect_equal(nrow(ab$references[[1]]), 102L)
  expect_equal(attr(ab, "n_requests"), 3L)
})

test_that("a short reference list served from its checkpoint warns again", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  log <- new.env()
  httr2::local_mocked_responses(mock_ref_pages(103L, ignore_startref = TRUE, log = log))
  retrieve <- function() {
    scopus_abstract("10.1/x", view = "REF", include = "references", cache_dir = cache)
  }
  first <- expect_warning(ab <- retrieve(), class = "scopus_warning_incomplete_references")
  spent <- length(log$urls)
  again <- expect_warning(resumed <- retrieve(),
                          class = "scopus_warning_incomplete_references")
  expect_length(log$urls, spent)
  expect_identical(resumed$references, ab$references)
  expect_identical(
    conditionMessage(again),
    paste0(conditionMessage(first), " The row was served from the checkpoint ",
           file.path(cache, "id-REF-paged-references-10_1_x.rds"),
           ". Delete that file to retrieve the identifier again.")
  )
  # The count the checkpoint keeps stays out of the result.
  expect_null(attr(ab, "reference_count"))

  # A checkpoint that records no count is served as it is.
  file <- list.files(cache, full.names = TRUE)
  row <- readRDS(file)
  attr(row, "reference_count") <- NULL
  saveRDS(row, file)
  expect_no_warning(retrieve())
})

test_that("a document that reports references and returns none is warned about", {
  # As the Python twin warns, since the empty list would otherwise read as a
  # document that cites nothing.
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(core = list(`prism:doi` = "10.1/x"), refcount = 12)
  })
  expect_warning(
    ab <- scopus_abstract("10.1/x", view = "FULL", include = "references"),
    "reports 12 references but only 0 were returned",
    class = "scopus_warning_incomplete_references"
  )
  expect_equal(nrow(ab$references[[1]]), 0L)
})

test_that("an empty REF page ends the paging", {
  local_scopus_test_env()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    if (calls == 1L) {
      return(mock_ref_pages(103L)(req))
    }
    mock_abstract_ref(references = list(), total = 103)
  })
  expect_warning(
    ab <- scopus_abstract("10.1/x", view = "REF", include = "references"),
    class = "scopus_warning_incomplete_references"
  )
  expect_equal(nrow(ab$references[[1]]), 40L)
  expect_equal(calls, 2L)
})

test_that("a failed later REF page fails the identifier, and its pages are counted", {
  # A partial bibliography is not a result: the identifier gets an NA row and
  # a warning, is not checkpointed, and every page already requested counts.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  serve <- mock_ref_pages(103L)
  httr2::local_mocked_responses(function(req) {
    if (identical(httr2::url_parse(req$url)$query$startref, "81")) {
      return(mock_json_response(list(), status = 404L))
    }
    serve(req)
  })
  expect_warning(
    ab <- scopus_abstract("10.1/x", view = "REF", include = "references", cache_dir = cache),
    "Could not retrieve"
  )
  expect_equal(nrow(ab$references[[1]]), 0L)
  expect_equal(attr(ab, "n_requests"), 3L)
  expect_length(list.files(cache), 0L)
})

test_that("REF checkpoints are keyed REF-paged, so a truncated 0.4.0 one is refetched", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  serve <- mock_ref_pages(103L)
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    serve(req)
  })
  # A checkpoint as 0.4.0 wrote it, holding the first page alone.
  legacy <- scopusflow:::scopus_abstract_row("10.1/x", list(), include = "references")
  legacy$references <- list(data.frame(position = "1", title = "Truncated"))
  saveRDS(legacy, file.path(cache, "id-REF-references-10_1_x.rds"))

  ab <- scopus_abstract("10.1/x", view = "REF", include = "references", cache_dir = cache)
  expect_equal(nrow(ab$references[[1]]), 103L)
  expect_equal(calls, 3L)
  expect_true(file.exists(file.path(cache, "id-REF-paged-references-10_1_x.rds")))

  again <- scopus_abstract("10.1/x", view = "REF", include = "references", cache_dir = cache)
  expect_equal(calls, 3L)
  expect_equal(nrow(again$references[[1]]), 103L)
})

test_that("a response omitting its reference count is parsed, not fatal", {
  # An absent count attribute made `as.integer(NULL)` an integer(0) that the
  # mismatch guard fed straight into `if`, aborting on a zero-length condition.
  # The error was a bare simpleError, so scopus_abstract()'s per-identifier
  # handler could not catch it and one malformed document lost the whole batch.
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_json_response(list(`abstracts-retrieval-response` = list(
      references = list(reference = list(
        list(`@id` = "1", `ref-info` = list(`ref-title` = list(`ref-titletext` = "Uncounted")))
      ))
    )))
  })
  ab <- expect_no_warning(
    scopus_abstract("10.1/x", view = "REF", include = "references")
  )
  expect_equal(nrow(ab$references[[1]]), 1L)
  expect_equal(ab$references[[1]]$title, "Uncounted")
})

test_that("a FULL-view response omitting @refcount is parsed, not fatal", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(
      core = list(`prism:doi` = "10.1/x"),
      references = list(list(
        `@id` = "1",
        `ref-info` = list(`ref-title` = list(`ref-titletext` = "Uncounted"))
      ))
    )
  })
  ab <- expect_no_warning(
    scopus_abstract("10.1/x", view = "FULL", include = "references")
  )
  expect_equal(nrow(ab$references[[1]]), 1L)
})

test_that("an entitlement 403 stops the batch with a clear, actionable message", {
  local_scopus_test_env()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_json_response(list(), status = 403L)
  })
  err <- tryCatch(
    scopus_abstract(c("10.1/a", "10.1/b", "10.1/c"), view = "FULL", include = "references"),
    error = function(e) e
  )
  expect_s3_class(err, "scopus_error_forbidden")
  expect_match(conditionMessage(err), "entitlement", ignore.case = TRUE)
  expect_match(conditionMessage(err), "FULL", fixed = TRUE)
  # Stops at the first 403 rather than repeating the same failure three times.
  expect_equal(calls, 1L)
})

test_that("a 403 suggests the fallback that suits the refused view", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) mock_json_response(list(), status = 403L))
  refusal <- function(...) {
    tryCatch(
      scopus_abstract(c("10.1/a", "10.1/b"), ...),
      scopus_error_forbidden = conditionMessage
    )
  }
  # The default, META_ABS: the request 0.4.0 made still gives the metadata.
  meta_abs <- refusal()
  expect_match(meta_abs, "view = \"META_ABS\"", fixed = TRUE)
  expect_match(meta_abs, "view = NULL", fixed = TRUE)
  expect_no_match(meta_abs, "FULL", fixed = TRUE)
  # FULL or REF: the other of the two.
  expect_match(
    refusal(view = "REF", include = "references"),
    "the other of \"FULL\"/\"REF\"", fixed = TRUE
  )
  # No view sent: the message still names the view Elsevier documents as the
  # default, since sprintf() would print nothing for NULL. It suggests neither
  # a reference view nor the request just refused.
  no_view <- refusal(view = NULL)
  expect_match(no_view, "view = \"META\"", fixed = TRUE)
  expect_no_match(no_view, "FULL", fixed = TRUE)
  expect_no_match(no_view, "view = NULL", fixed = TRUE)
})

# A server whose key runs out of quota at the `at`-th request: before that it
# serves each DOI's record, from then on a 429 marked QUOTA_EXCEEDED.
mock_quota_runs_out <- function(at, log = new.env()) {
  log$calls <- 0L
  function(req) {
    log$calls <- log$calls + 1L
    if (log$calls >= at) {
      return(mock_json_response(list(), status = 429L, headers = list(
        `X-ELS-Status` = "QUOTA_EXCEEDED - Quota Exceeded",
        `X-RateLimit-Remaining` = "0",
        `X-RateLimit-Reset` = "1700000000"
      )))
    }
    doi <- mock_request_doi(req)
    mock_abstract(list(`prism:doi` = doi, `dc:title` = paste("Title of", doi)))
  }
}

test_that("a spent quota stops the batch and keeps the rows already retrieved", {
  # Every remaining identifier used to be tried (three times each, live) and
  # become an NA row with its own warning.
  local_scopus_test_env()
  log <- new.env()
  httr2::local_mocked_responses(mock_quota_runs_out(4L, log))
  ids <- sprintf("10.1/%02d", 1:10)
  warned <- list()
  ab <- withCallingHandlers(
    scopus_abstract(ids),
    warning = function(w) {
      warned[[length(warned) + 1L]] <<- w
      invokeRestart("muffleWarning")
    }
  )
  expect_equal(log$calls, 4L)
  expect_equal(attr(ab, "n_requests"), 4L)
  expect_equal(nrow(ab), 10L)
  expect_equal(ab$id, ids)
  expect_equal(ab$title[1:3], paste("Title of", ids[1:3]))
  expect_true(all(is.na(ab$title[4:10])))
  expect_length(warned, 1L)
  w <- warned[[1]]
  expect_s3_class(w, "scopus_warning_quota_exceeded")
  expect_match(conditionMessage(w), "10.1/04", fixed = TRUE)
  expect_match(conditionMessage(w), "7 identifiers", fixed = TRUE)
  expect_match(conditionMessage(w), "2023-11-14 22:13:20 UTC", fixed = TRUE)
  # The quota attribute is the 429's, which says the quota is spent.
  expect_match(attr(ab, "quota")$status, "^QUOTA_EXCEEDED")
})

test_that("after a spent quota, checkpoints are still served and NA rows never written", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  ids <- c("10.1/a", "10.1/b", "10.1/c", "10.1/d")
  # A first run checkpoints the last identifier alone.
  httr2::local_mocked_responses(function(req) {
    mock_abstract(list(`prism:doi` = mock_request_doi(req), `dc:title` = "Cached"))
  })
  scopus_abstract(ids[4], cache_dir = cache)

  log <- new.env()
  httr2::local_mocked_responses(mock_quota_runs_out(2L, log))
  expect_warning(
    ab <- scopus_abstract(ids, cache_dir = cache),
    class = "scopus_warning_quota_exceeded"
  )
  expect_equal(log$calls, 2L)
  expect_equal(ab$title, c("Title of 10.1/a", NA, NA, "Cached"))
  # The rows retrieved are checkpointed, the NA rows are not.
  expect_length(list.files(cache, pattern = "^id-"), 2L)
})

test_that("scopus_corpus() inherits the stop at a spent quota", {
  local_scopus_test_env()
  log <- new.env()
  httr2::local_mocked_responses(function(req) {
    log$calls <- (log$calls %||% 0L) + 1L
    if (log$calls >= 2L) {
      return(mock_json_response(list(), status = 429L, headers = list(
        `X-ELS-Status` = "QUOTA_EXCEEDED - Quota Exceeded"
      )))
    }
    mock_abstract_full(core = list(`prism:doi` = mock_request_doi(req)), refcount = 0)
  })
  records <- data.frame(doi = c("10.1/a", "10.1/b", "10.1/c"), title = "T", year = 2020L)
  expect_warning(
    corpus <- scopus_corpus(records),
    class = "scopus_warning_quota_exceeded"
  )
  expect_equal(log$calls, 2L)
  expect_equal(nrow(corpus), 3L)
})

test_that("caching writes per-identifier files and resume avoids re-fetching", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_abstract(list(`prism:doi` = "10.1/a"))
  })
  scopus_abstract(c("10.1/a", "10.1/b"), cache_dir = cache, resume = TRUE)
  first_calls <- calls
  expect_equal(length(list.files(cache, pattern = "^id-")), 2L)

  ab <- scopus_abstract(c("10.1/a", "10.1/b"), cache_dir = cache, resume = TRUE)
  expect_equal(calls, first_calls)  # served from cache, no new requests
  expect_equal(nrow(ab), 2L)
})

test_that("named identifiers resume from their own checkpoints", {
  # trimws() keeps names, and the name kept each checkpoint from matching the
  # identifier that wrote it, so every resume spent the batch's requests again.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_abstract(list(`prism:doi` = mock_request_doi(req), `dc:title` = "T"))
  })
  ids <- c(first = "10.1/a", second = "10.1/b")
  first <- scopus_abstract(ids, cache_dir = cache)
  expect_null(names(first$id))
  again <- expect_no_warning(scopus_abstract(ids, cache_dir = cache))
  expect_equal(calls, 2L)
  expect_identical(again$id, c("10.1/a", "10.1/b"))
})

test_that("a cache_dir that is not a directory is refused before any request", {
  local_scopus_test_env()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_abstract(list(`prism:doi` = "10.1/a"))
  })
  file <- withr::local_tempfile()
  writeLines("not a directory", file)
  err <- expect_error(scopus_abstract("10.1/a", cache_dir = file),
                      class = "scopus_error_bad_input")
  expect_s3_class(err, "scopus_error")
  expect_equal(calls, 0L)
  for (bad in list(1, c("a", "b"), NA_character_)) {
    expect_error(scopus_abstract("10.1/a", cache_dir = bad),
                 class = "scopus_error_bad_input")
  }
  expect_equal(calls, 0L)
})

test_that("a checkpoint that cannot be written warns and keeps the row", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(function(req) {
    mock_abstract(list(`prism:doi` = mock_request_doi(req), `dc:title` = "Kept"))
  })
  blocked <- sprintf("id-META_ABS-none-%s.rds", scopusflow:::scopus_safe_filename("10.1/a"))
  dir.create(file.path(cache, blocked))

  caught <- list()
  ab <- withCallingHandlers(
    scopus_abstract(c("10.1/a", "10.1/b"), cache_dir = cache, resume = FALSE),
    warning = function(w) {
      caught[[length(caught) + 1L]] <<- w
      invokeRestart("muffleWarning")
    }
  )
  expect_length(caught, 1L)
  expect_s3_class(caught[[1]], "scopus_warning_cache_unwritable")
  expect_equal(ab$title, c("Kept", "Kept"))
  expect_equal(attr(ab, "n_requests"), 2L)
  expect_equal(length(list.files(cache, pattern = "^id-.*10_1_b")), 1L)
})

test_that("a failed retrieval is not checkpointed, so a resumed run retries it", {
  # The all-NA row a failure degrades to keeps the batch alive, but written to
  # the cache it would be served back as data on resume, never retried.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  fail <- TRUE
  httr2::local_mocked_responses(function(req) {
    if (fail) {
      mock_json_response(list(), status = 500L)
    } else {
      mock_abstract(list(`prism:doi` = "10.1/a", `dc:title` = "Recovered"))
    }
  })

  expect_warning(
    first <- scopus_abstract("10.1/a", cache_dir = cache, resume = TRUE)
  )
  expect_true(is.na(first$title))
  expect_equal(length(list.files(cache, pattern = "^id-")), 0L)

  fail <- FALSE
  second <- scopus_abstract("10.1/a", cache_dir = cache, resume = TRUE)
  expect_equal(second$title, "Recovered")
  expect_equal(length(list.files(cache, pattern = "^id-")), 1L)
})

test_that("identifiers colliding on one cache filename are never served each other's row", {
  # scopus_safe_filename() maps every non-alphanumeric to "_", so these two
  # distinct identifiers share a checkpoint path.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  ids <- c("10.1/a.b", "10.1/a-b")
  expect_identical(scopusflow:::scopus_safe_filename(ids[1]),
                   scopusflow:::scopus_safe_filename(ids[2]))

  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    doi <- mock_request_doi(req)
    mock_abstract(list(`prism:doi` = doi, `dc:title` = doi))
  })

  # Within one batch the second id finds the first's row in the shared file
  # and must refetch rather than serve it.
  expect_warning(
    first <- scopus_abstract(ids, cache_dir = cache, resume = TRUE),
    class = "scopus_warning_cache_mismatch"
  )
  expect_equal(calls, 2L)
  expect_equal(first$title, ids)   # each identifier got its own record

  # On resume the shared file holds the other id's row for whichever is asked,
  # so both are misses again, and neither is handed the wrong record.
  mismatches <- 0L
  withCallingHandlers(
    again <- scopus_abstract(ids, cache_dir = cache, resume = TRUE),
    scopus_warning_cache_mismatch = function(w) {
      mismatches <<- mismatches + 1L
      invokeRestart("muffleWarning")
    }
  )
  expect_equal(mismatches, 2L)
  expect_equal(again$id, ids)
  expect_equal(again$title, ids)
})

test_that("the cache key carries the include set, so extras are not served stale", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(
      core = list(`prism:doi` = "10.1/a"),
      authkeywords = list(`author-keyword` = list(list(`$` = "graphene")))
    )
  })
  scopus_abstract("10.1/a", view = "FULL", cache_dir = cache, resume = TRUE)
  # The same identifier with extras requested is a different cache entry, so
  # the keywords arrive rather than the cached keyword-less row being served.
  ab <- scopus_abstract(
    "10.1/a", view = "FULL", include = "keywords",
    cache_dir = cache, resume = TRUE
  )
  expect_true("authkeywords" %in% names(ab))
  expect_equal(ab$authkeywords, "graphene")
})

test_that("rows with differing columns are filled to the union, not a bind error", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(function(req) {
    mock_abstract_full(
      core = list(`prism:doi` = "10.1/b"),
      authkeywords = list(`author-keyword` = list(list(`$` = "graphene")))
    )
  })
  # A hand-migrated or legacy cache entry can hold a row with fewer columns
  # than a freshly fetched one; the batch must bind on the column union
  # rather than erroring, as scopus_bind_records() already does for plans.
  legacy <- scopusflow:::scopus_abstract_row("10.1/a", list())
  saveRDS(legacy, file.path(
    cache,
    sprintf("id-FULL-keywords-%s.rds", scopusflow:::scopus_safe_filename("10.1/a"))
  ))
  ab <- scopus_abstract(
    c("10.1/a", "10.1/b"), view = "FULL", include = "keywords",
    cache_dir = cache, resume = TRUE
  )
  expect_equal(nrow(ab), 2L)
  expect_true(is.na(ab$authkeywords[1]))
  expect_equal(ab$authkeywords[2], "graphene")
})

test_that("n_requests and quota are attached, since this is quota-costly per document", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    mock_json_response(
      list(`abstracts-retrieval-response` = list(coredata = list(`prism:doi` = "10.1/a"))),
      headers = list(`X-RateLimit-Remaining` = "4321")
    )
  })
  ab <- scopus_abstract(c("10.1/a", "10.1/b"))
  expect_equal(attr(ab, "n_requests"), 2L)
  expect_equal(attr(ab, "quota")$remaining, 4321)
})
