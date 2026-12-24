test_that("scopus_count returns the reported total with quota attached", {
  local_scopus_test_env()
  httr2::local_mocked_responses(
    mock_corpus(total = 137L, headers = list(`X-RateLimit-Remaining` = "99"))
  )
  n <- scopus_count("anything")
  expect_equal(as.numeric(n), 137)
  expect_equal(attr(n, "quota")$remaining, 99)
})

test_that("scopus_fetch paginates and binds once", {
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 7L))
  recs <- scopus_fetch("anything", page_size = 2L)
  expect_s3_class(recs, "scopus_records")
  expect_equal(nrow(recs), 7L)
  expect_equal(recs$entry_number, 1:7)
  expect_false(anyDuplicated(recs$doi) > 0)
  expect_equal(attr(recs, "total_results"), 7L)
})

test_that("max_results limits retrieval", {
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 100L))
  recs <- scopus_fetch("anything", max_results = 10L, page_size = 4L)
  expect_equal(nrow(recs), 10L)
})

test_that("a finite max_results travels with the retrieval, under either paging", {
  # The search record has to name a cap the retrieval stopped at, and it can
  # only read what the set carries. An uncapped retrieval carries nothing, so
  # existing sets and the golden search records are unchanged.
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_paged_corpus(total = 30L))
  expect_equal(attr(scopus_fetch("anything", max_results = 10L, page_size = 4L),
                    "max_results"), 10)
  expect_equal(attr(scopus_fetch("anything", max_results = 7L, page_size = 5L,
                                 cursor = TRUE), "max_results"), 7)
  expect_null(attr(scopus_fetch("anything", page_size = 10L), "max_results"))
  expect_null(attr(scopus_fetch("anything", page_size = 10L, cursor = TRUE),
                   "max_results"))
})

test_that("a max_results past integer range retrieves, rather than coercing to NA", {
  # The validator accepts any finite whole number. as.integer() used to run on
  # the way out, so a cap past 2^31 became NA, every `n >= max_results` after it
  # was NA, and the retrieval died on an untyped "missing value where
  # TRUE/FALSE needed". A cap this wide simply never bites.
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 12L))
  recs <- expect_no_warning(scopus_fetch("anything", max_results = 1e10, page_size = 5L))
  expect_equal(nrow(recs), 12L)
  # A cap that does fit stays an integer, so nothing downstream changes type.
  expect_type(scopus_check_max_results(25), "integer")
  expect_type(scopus_check_max_results(1e10), "double")
})

test_that("retrieval is capped at the API ceiling with a warning", {
  local_scopus_test_env()
  withr::local_options(scopusflow.hard_cap = 6L)
  httr2::local_mocked_responses(mock_corpus(total = 20L))
  expect_warning(
    recs <- scopus_fetch("anything", page_size = 2L),
    class = "scopus_warning_capped"
  )
  expect_equal(nrow(recs), 6L)
})

test_that("no cap warning when max_results already asks for less than the ceiling", {
  # The caller asked for 3 records and received 3. Telling them the retrieval
  # was truncated, and to restructure it with cursor paging or a year
  # partition, would be false.
  local_scopus_test_env()
  withr::local_options(scopusflow.hard_cap = 6L)
  httr2::local_mocked_responses(mock_corpus(total = 20L))
  recs <- expect_no_warning(scopus_fetch("anything", max_results = 3L, page_size = 2L))
  expect_equal(nrow(recs), 3L)
})

test_that("a huge total still triggers the cap warning (no integer overflow)", {
  local_scopus_test_env()
  withr::local_options(scopusflow.hard_cap = 6L)
  # Far beyond the 32-bit integer ceiling.
  httr2::local_mocked_responses(function(req) {
    mock_search_results(mock_entries(2L), total = 3000000000)
  })
  expect_warning(
    recs <- scopus_fetch("anything", page_size = 2L),
    class = "scopus_warning_capped"
  )
  expect_equal(attr(recs, "total_results"), 3e9)
})

test_that("fetching stops when the server serves fewer records than its total", {
  local_scopus_test_env()
  served <- 5L
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    q <- httr2::url_parse(req$url)$query
    start <- as.integer(if (is.null(q$start)) 0L else q$start)
    count <- as.integer(if (is.null(q$count)) 25L else q$count)
    n <- max(0L, min(count, served - start))
    entries <- if (n > 0L) mock_entries(n, offset = start) else {
      list(list(error = "Result set was empty"))
    }
    # Report a total far larger than what is actually served.
    mock_search_results(entries, total = 100L)
  })
  # 5 records of a reported 100 is a shortfall, which scopus_fetch() reports as
  # scopus_fetch_plan() reports it for a cell.
  expect_warning(
    recs <- scopus_fetch("anything", page_size = 2L),
    class = "scopus_warning_shortfall"
  )
  expect_equal(nrow(recs), 5L)
  # Two full pages, a short one, then the empty page that ends the harvest; no
  # run to the ceiling.
  expect_lte(calls, 4L)
})

# A server that caps every page at `cap` entries, as a key whose entitlement
# allows fewer records a request than were asked for does, over a set of
# `total` records. With `report_total = FALSE` the response omits the total.
mock_capped_pages <- function(cap, total, report_total = TRUE) {
  function(req) {
    q <- httr2::url_parse(req$url)$query
    start <- as.integer(if (is.null(q$start)) 0L else q$start)
    count <- as.integer(if (is.null(q$count)) 25L else q$count)
    n <- min(count, cap, max(0L, total - start))
    entries <- if (n > 0L) mock_entries(n, offset = start) else {
      list(list(error = "Result set was empty"))
    }
    if (report_total) {
      mock_search_results(entries, total = total)
    } else {
      mock_json_response(list(`search-results` = list(entry = entries)))
    }
  }
}

test_that("offset paging advances by the records received, not by the page asked for", {
  # A page shorter than requested is not the end of the set when the server caps
  # its pages. Advancing the offset by the page size stepped over the records
  # between those received and the next offset, and the short page ended the
  # harvest: 20 of 60 records came back here, with no warning.
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_capped_pages(cap = 10L, total = 60L))
  recs <- expect_no_warning(scopus_fetch("anything", page_size = 25L))
  expect_equal(nrow(recs), 60L)
  expect_equal(recs$doi, sprintf("10.1000/mock.%04d", 1:60))
  expect_equal(recs$entry_number, 1:60)
})

test_that("offset paging without a reported total runs until an empty page", {
  # With no total to page towards, only an empty page shows that the set has
  # ended. A first page shorter than requested used to end the harvest at once.
  local_scopus_test_env()
  httr2::local_mocked_responses(
    mock_capped_pages(cap = 10L, total = 60L, report_total = FALSE)
  )
  recs <- expect_no_warning(scopus_fetch("anything", page_size = 25L))
  expect_equal(nrow(recs), 60L)
  expect_equal(recs$doi, sprintf("10.1000/mock.%04d", 1:60))
})

test_that("a search without a reported total that reaches the ceiling says more may exist", {
  local_scopus_test_env()
  withr::local_options(scopusflow.hard_cap = 6L)
  httr2::local_mocked_responses(
    mock_capped_pages(cap = 2L, total = 20L, report_total = FALSE)
  )
  capped <- expect_warning(
    recs <- scopus_fetch("anything", page_size = 2L),
    class = "scopus_warning_capped"
  )
  expect_equal(nrow(recs), 6L)
  expect_true(is.na(attr(recs, "total_results")))
  expect_match(conditionMessage(capped), "stopped at the first 6 records, so more may exist",
               fixed = TRUE)
  expect_match(conditionMessage(capped), "Use scopus_fetch(cursor = TRUE)", fixed = TRUE)

  # A cap the caller set at or below the ceiling is met in full.
  expect_no_warning(scopus_fetch("anything", max_results = 6L, page_size = 2L))
  # A set that ends below the ceiling ends on an empty page, and nothing is
  # left behind.
  httr2::local_mocked_responses(
    mock_capped_pages(cap = 2L, total = 5L, report_total = FALSE)
  )
  expect_no_warning(scopus_fetch("anything", page_size = 2L))
})

test_that("a later page without an entry element ends the harvest, and it warns", {
  # The page's header fields used to be taken for its records: blank rows
  # brought the count up to the total, which silenced the shortfall warning.
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) {
    q <- httr2::url_parse(req$url)$query
    results <- list(`opensearch:totalResults` = "20", `opensearch:startIndex` = "0",
                    link = list(), cursor = list(`@next` = "page-2"))
    if (identical(q$start, "0") || identical(q$cursor, "*")) results$entry <- mock_entries(5L)
    mock_json_response(list(`search-results` = results))
  })
  for (cursor in c(FALSE, TRUE)) {
    expect_warning(
      recs <- scopus_fetch("anything", page_size = 5L, cursor = cursor),
      class = "scopus_warning_shortfall"
    )
    expect_equal(nrow(recs), 5L)
    expect_false(anyNA(recs$doi))
  }
})

test_that("a harvest short of the reported total warns", {
  local_scopus_test_env()
  # The server reports 40 records but serves 3 and then nothing.
  httr2::local_mocked_responses(function(req) {
    q <- httr2::url_parse(req$url)$query
    start <- as.integer(if (is.null(q$start)) 0L else q$start)
    entries <- if (start < 3L) mock_entries(3L - start, offset = start) else {
      list(list(error = "Result set was empty"))
    }
    mock_search_results(entries, total = 40L)
  })
  cnd <- expect_warning(
    recs <- scopus_fetch("anything", page_size = 3L),
    class = "scopus_warning_shortfall"
  )
  expect_equal(nrow(recs), 3L)
  expect_match(conditionMessage(cnd),
               "Retrieved 3 record(s), but the Scopus API reports 40 for this query",
               fixed = TRUE)
})

test_that("a retrieval stopped by max_results or at the ceiling is not a shortfall", {
  # A cap the caller set is short by request, and a retrieval stopped at the
  # offset ceiling has its own warning, which names the remedy.
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 100L))
  expect_no_warning(scopus_fetch("anything", max_results = 6L, page_size = 3L))
  withr::local_options(scopusflow.hard_cap = 6L)
  warnings <- character()
  withCallingHandlers(
    recs <- scopus_fetch("anything", page_size = 2L),
    warning = function(cnd) {
      warnings <<- c(warnings, class(cnd)[1])
      invokeRestart("muffleWarning")
    }
  )
  expect_equal(nrow(recs), 6L)
  expect_identical(warnings, "scopus_warning_capped")
})

test_that("an empty corpus yields zero rows", {
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 0L))
  recs <- scopus_fetch("anything")
  expect_equal(nrow(recs), 0L)
})

test_that("quota is attached to fetched records", {
  local_scopus_test_env()
  httr2::local_mocked_responses(
    mock_corpus(total = 3L, headers = list(`X-RateLimit-Remaining` = "42"))
  )
  recs <- scopus_fetch("anything", page_size = 2L)
  expect_equal(attr(recs, "quota")$remaining, 42)
})

test_that("cursor pagination retrieves the whole set without a 5000 cap", {
  local_scopus_test_env()
  withr::local_options(scopusflow.hard_cap = 6L) # would bite offset paging, not cursor
  httr2::local_mocked_responses(mock_cursor_corpus(total = 450L))
  recs <- scopus_fetch("anything", cursor = TRUE, page_size = 200L)
  expect_equal(nrow(recs), 450L)
  expect_equal(recs$entry_number, 1:450)
  expect_equal(attr(recs, "total_results"), 450)
})

test_that("cursor pagination reaches beyond 5000 records", {
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_cursor_corpus(total = 12000L))
  recs <- scopus_fetch("anything", cursor = TRUE, page_size = 200L, max_results = 7000L)
  expect_equal(nrow(recs), 7000L)
})

test_that("cursor pagination terminates when the cursor stops advancing", {
  local_scopus_test_env()
  calls <- 0L
  # The cursor never advances: the stall guard, not the mock, must stop the loop.
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    q <- httr2::url_parse(req$url)$query
    count <- as.integer(if (is.null(q$count)) 25L else q$count)
    mock_json_response(list(`search-results` = list(
      entry = mock_entries(count, offset = 0L),
      cursor = list(`@next` = "STUCK")
    )))
  })
  recs <- scopus_fetch("anything", cursor = TRUE, page_size = 10L)
  expect_lte(calls, 2L)
})

test_that("cursor pagination makes no more requests than max_results needs", {
  local_scopus_test_env()
  calls <- 0L
  corpus <- mock_cursor_corpus(total = 5000L)
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    corpus(req)
  })
  recs <- scopus_fetch("anything", cursor = TRUE, page_size = 200L, max_results = 1000L)
  expect_equal(nrow(recs), 1000L)
  expect_lte(calls, 1000L / 200L + 1L)
})

test_that("cursor pagination stops at the page ceiling if the API never ends", {
  local_scopus_test_env()
  withr::local_options(scopusflow.max_cursor_pages = 3L)
  httr2::local_mocked_responses(mock_cursor_runaway())
  expect_warning(
    recs <- scopus_fetch("anything", cursor = TRUE, page_size = 10L),
    class = "scopus_warning_capped"
  )
  expect_equal(nrow(recs), 30L) # three pages of ten, then the backstop fires
})

test_that("invalid max_results and page_size are rejected without network", {
  local_scopus_test_env()
  expect_error(scopus_fetch("x", max_results = 0), class = "scopus_error_bad_input")
  expect_error(scopus_fetch("x", max_results = 2.5), class = "scopus_error_bad_input")
  expect_error(scopus_fetch("x", page_size = 201), class = "scopus_error_bad_input")
  expect_error(scopus_fetch("x", view = "COMPLETE", page_size = 26),
               class = "scopus_error_bad_input")
})

test_that("a single request suffices when the page covers all results", {
  local_scopus_test_env()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 150L)(req)
  })
  # STANDARD view defaults to a 200-record page, so 150 results need one request.
  recs <- scopus_fetch("anything")
  expect_equal(nrow(recs), 150L)
  expect_equal(calls, 1L)
})

test_that("scopus_fetch(view = 'COMPLETE') carries authkeywords through end to end", {
  local_scopus_test_env()
  entries <- list(
    list(`prism:doi` = "10.1/a", authkeywords = "graphene | supercapacitor"),
    list(`prism:doi` = "10.1/b")
  )
  httr2::local_mocked_responses(function(req) mock_search_results(entries, total = 2L))
  recs <- scopus_fetch("anything", view = "COMPLETE", page_size = 25L)
  expect_true("authkeywords" %in% names(recs))
  expect_equal(recs$authkeywords, c("graphene | supercapacitor", NA_character_))
})

test_that("scopus_fetch(view = 'STANDARD') never carries authkeywords, even if present", {
  local_scopus_test_env()
  # A defensive check: even if a STANDARD-view response somehow carried the
  # field, the column must not appear, since STANDARD-view output must stay
  # byte-for-byte identical to the pre-existing schema.
  entries <- list(list(`prism:doi` = "10.1/a", authkeywords = "should not appear"))
  httr2::local_mocked_responses(function(req) mock_search_results(entries, total = 1L))
  recs <- scopus_fetch("anything")
  expect_false("authkeywords" %in% names(recs))
  expect_identical(names(recs), scopusflow:::scopus_records_columns())
})

test_that("scopus_fetch(fields = 'extended') keeps the extended fields under either paging", {
  local_scopus_test_env()
  fx <- extended_fixture()
  httr2::local_mocked_responses(function(req) {
    mock_search_results(list(fx$complete), total = 1L)
  })
  complete <- scopus_fetch("screening", field = "TITLE", view = "COMPLETE",
                           fields = "extended")
  expect_record_row(complete, fx$expected$complete)
  # The default keeps the core fields.
  expect_identical(names(scopus_fetch("screening", field = "TITLE", view = "COMPLETE")),
                   c(scopusflow:::scopus_records_columns(), "authkeywords"))

  httr2::local_mocked_responses(function(req) {
    mock_json_response(list(`search-results` = list(
      `opensearch:totalResults` = "1", entry = list(fx$standard), cursor = list()
    )))
  })
  standard <- scopus_fetch("screening", field = "TITLE", cursor = TRUE,
                           fields = "extended")
  expect_record_row(standard, fx$expected$standard)
})

test_that("fields is checked before any request", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) stop("no request was expected"))
  expect_error(scopus_fetch("x", fields = "all"), class = "scopus_error_bad_input")
  expect_error(scopus_fetch_plan(scopus_plan("x", years = 2020L), fields = "all"),
               class = "scopus_error_bad_input")
})

test_that("a retrieval is dated and attributed to the version that took it", {
  # `citations` is a snapshot value, and the change-tracking workflow rests on
  # diffing two pulls, so a saved set that cannot say when it was taken cannot
  # honestly be compared with another.
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 2L))

  before <- Sys.time()
  recs <- scopus_fetch("anything")
  stamp <- attr(recs, "retrieved_at")
  expect_s3_class(stamp, "POSIXct")
  expect_gte(as.numeric(stamp), as.numeric(before))
  expect_equal(attr(recs, "scopusflow_version"),
               as.character(utils::packageVersion("scopusflow")))

  # Attributes, not columns, so the documented schema is untouched.
  expect_identical(names(recs), scopusflow:::scopus_records_columns())
})

test_that("cursor paging dates its retrieval too", {
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_cursor_corpus(total = 3L))
  recs <- scopus_fetch("anything", cursor = TRUE, page_size = 2L)
  expect_s3_class(attr(recs, "retrieved_at"), "POSIXct")
  expect_false(is.null(attr(recs, "scopusflow_version")))
})

test_that("a retrieval records the latest time as well as the earliest", {
  # One search has one time, so the two agree. A combined set takes the
  # earliest of one and the latest of the other (see test-cache.R).
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 2L))
  recs <- scopus_fetch("anything")
  expect_s3_class(attr(recs, "retrieved_until"), "POSIXct")
  expect_identical(attr(recs, "retrieved_until"), attr(recs, "retrieved_at"))
})

test_that("scopus_fetch() attaches the one-cell plan it ran", {
  # Without it, the search record called the year limit unrecorded and the
  # field tag unknown, although the call had sent both.
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 3L))
  recs <- scopus_fetch("graphene", field = "title-abs-key", years = c(2015L, 2020L))
  expect_identical(
    attr(recs, "plan"),
    scopus_plan("graphene", years = c(2015L, 2020L), field = "TITLE-ABS-KEY",
                partition = "none")
  )
  report <- scopus_search_report(recs)
  expect_equal(report$field, "TITLE-ABS-KEY")
  expect_equal(report$years, "2015 to 2020")
  expect_equal(report$prisma$source[8], "record")
  # The set's own counts survive the plan, which has one cell to give them to.
  expect_equal(report$reported_total, 3)
  expect_true(grepl("  1 (2015-2020): 3 retrieved, 3 reported, complete",
                    format(report, style = "report"), fixed = TRUE))

  expect_identical(attr(scopus_fetch("anything"), "plan"), scopus_plan("anything"))
  cursor <- local({
    httr2::local_mocked_responses(mock_cursor_corpus(total = 3L))
    scopus_fetch("anything", view = "COMPLETE", page_size = 10L, cursor = TRUE)
  })
  expect_identical(attr(cursor, "plan"),
                   scopus_plan("anything", view = "COMPLETE", page_size = 10L))

  # The plan is built from the arguments already checked, so a query warning
  # is raised once, not again for the plan.
  n <- 0L
  withCallingHandlers(
    scopus_fetch("INDEXTERMS(graphene)"),
    scopus_warning_query_syntax = function(w) {
      n <<- n + 1L
      invokeRestart("muffleWarning")
    }
  )
  expect_equal(n, 1L)
})
