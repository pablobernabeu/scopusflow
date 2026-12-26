test_that("scopus_fetch_plan executes every cell and re-numbers entries", {
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 2L))
  plan <- scopus_plan("x", years = 2018:2020, partition = "year")
  recs <- scopus_fetch_plan(plan)
  expect_s3_class(recs, "scopus_records")
  expect_equal(nrow(recs), 6L)          # 2 per year x 3 years
  expect_equal(recs$entry_number, 1:6)
  expect_s3_class(attr(recs, "plan"), "scopus_plan")
})

test_that("caching writes per-cell files and resume avoids re-fetching", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 1L)(req)
  })
  plan <- scopus_plan("x", years = 2019:2020, partition = "year")

  scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)
  first_calls <- calls
  expect_true(length(list.files(cache, pattern = "cell-")) == 2L)

  # Second run should serve both cells from cache (no new requests).
  recs <- scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)
  expect_equal(calls, first_calls)
  expect_equal(nrow(recs), 2L)
})

test_that("a checkpoint from a different plan is refetched, not served", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 1L)(req)
  })

  plan_a <- scopus_plan("graphene", years = 2020)
  scopus_fetch_plan(plan_a, cache_dir = cache, resume = TRUE)
  first_calls <- calls

  # A different plan pointed at the same cache_dir must not be served plan A's
  # records: the mismatching checkpoint is a cache miss, refetched and
  # overwritten.
  plan_b <- scopus_plan("perovskite", years = 2020)
  expect_warning(
    recs <- scopus_fetch_plan(plan_b, cache_dir = cache, resume = TRUE),
    class = "scopus_warning_cache_mismatch"
  )
  expect_gt(calls, first_calls)
  expect_true(all(recs$query == plan_b$query[1]))

  # The overwritten checkpoint then serves plan B from cache.
  calls_after <- calls
  scopus_fetch_plan(plan_b, cache_dir = cache, resume = TRUE)
  expect_equal(calls, calls_after)
})

test_that("a query picked from a named vector resumes from its own checkpoints", {
  # The name travelled on the plan's query and was lost from the records', so
  # each resume took the checkpoint for another request's and fetched it again.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 1L)(req)
  })
  queries <- c(main = "graphene", other = "cobalt")
  plan <- scopus_plan(queries["main"], years = 2019:2020, partition = "year")
  expect_null(names(plan$query))
  expect_null(names(attr(plan, "base_query")))
  expect_null(names(scopus_trend(queries["main"], years = 2019)$query))
  calls <- 0L
  scopus_fetch_plan(plan, cache_dir = cache)
  expect_equal(calls, 2L)
  expect_no_warning(scopus_fetch_plan(plan, cache_dir = cache))
  expect_equal(calls, 2L)

  # A plan saved with the name, and a checkpoint whose manifest kept it, still
  # match the same query without it.
  named <- plan
  named$query <- c(main = "graphene", main = "graphene")
  expect_no_warning(scopus_fetch_plan(named, cache_dir = cache))
  for (file in list.files(cache, full.names = TRUE)) {
    saved <- readRDS(file)
    names(attr(saved, "cache_meta")$query) <- "main"
    saveRDS(saved, file)
  }
  expect_no_warning(scopus_fetch_plan(plan, cache_dir = cache))
  expect_equal(calls, 2L)
})

test_that("a year-partitioned plan does not serve another year's checkpoint", {
  # Every cell of a year-partitioned plan carries the same wrapped query, the
  # year travelling separately as the `date` parameter, so keying checkpoints on
  # the cell index alone let two plans over overlapping year spans hand each
  # other the wrong years, silently.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(function(req) {
    date <- httr2::url_parse(req$url)$query$date
    mock_search_results(
      list(list(`prism:doi` = paste0("10.1/", date), `dc:title` = date)),
      total = 1L
    )
  })

  scopus_fetch_plan(scopus_plan("x", years = 2015:2016, partition = "year"),
                    cache_dir = cache, resume = TRUE)
  recs <- scopus_fetch_plan(scopus_plan("x", years = 2016:2017, partition = "year"),
                            cache_dir = cache, resume = TRUE)
  expect_equal(recs$title, c("2016", "2017"))

  # The 2016 cell is shared between the two plans, but it sits at a different
  # position in each, so each keeps its own checkpoint.
  expect_setequal(
    list.files(cache, pattern = "^cell-"),
    c("cell-001-2015.rds", "cell-002-2016.rds", "cell-001-2016.rds",
      "cell-002-2017.rds")
  )
})

test_that("a checkpoint truncated by max_results is not served to a wider request", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(mock_corpus(total = 40L))
  plan <- scopus_plan("x", years = 2020, partition = "year")

  expect_equal(nrow(scopus_fetch_plan(plan, max_results = 5, cache_dir = cache,
                                      resume = TRUE)), 5L)
  expect_warning(
    recs <- scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE),
    class = "scopus_warning_cache_mismatch"
  )
  expect_equal(nrow(recs), 40L)

  # A narrower request is served from the wider checkpoint, trimmed to its own
  # cap, and costs nothing.
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 40L)(req)
  })
  expect_equal(nrow(scopus_fetch_plan(plan, max_results = 5, cache_dir = cache,
                                      resume = TRUE)), 5L)
  expect_equal(calls, 0L)
})

test_that("a checkpoint holding more than the request is served trimmed to the cap", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 5L)(req)
  })
  plan <- scopus_plan("x", years = 2020, partition = "year")

  expect_equal(nrow(scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)), 5L)
  after_first <- calls

  recs <- scopus_fetch_plan(plan, max_results = 2, cache_dir = cache, resume = TRUE)
  expect_equal(calls, after_first)   # served from cache, no new requests
  expect_equal(nrow(recs), 2L)
  # Provenance survives the trim.
  expect_s3_class(attr(recs, "retrieved_at"), "POSIXct")
  expect_identical(attr(recs, "view"), "STANDARD")

  # The checkpoint on disk keeps all five rows for a later, wider request.
  expect_equal(nrow(scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)), 5L)
  expect_equal(calls, after_first)

  # The trimmed copy restates each provenance attribute, the latest retrieval
  # time among them, since subsetting cannot be trusted to keep them.
  cached <- scopus_fetch("x")
  attr(cached, "retrieved_until") <- attr(cached, "retrieved_at") + 60
  served <- scopusflow:::scopus_serve_checkpoint(cached, 2)
  expect_equal(nrow(served), 2L)
  expect_identical(attr(served, "retrieved_until"), attr(cached, "retrieved_until"))
})

test_that("a zero-row checkpoint is not served to a different query", {
  # An empty cell has no query column values, so the record-column guard passes
  # it vacuously; the manifest's own copy of the query has to reject the
  # mismatch.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 0L)(req)
  })

  recs_a <- scopus_fetch_plan(scopus_plan("graphene", years = 2020),
                              cache_dir = cache, resume = TRUE)
  expect_equal(nrow(recs_a), 0L)
  first_calls <- calls

  expect_warning(
    recs_b <- scopus_fetch_plan(scopus_plan("perovskite", years = 2020),
                                cache_dir = cache, resume = TRUE),
    class = "scopus_warning_cache_mismatch"
  )
  expect_gt(calls, first_calls)
  expect_equal(nrow(recs_b), 0L)

  # The overwritten checkpoint then serves its own query from cache.
  calls_after <- calls
  scopus_fetch_plan(scopus_plan("perovskite", years = 2020),
                    cache_dir = cache, resume = TRUE)
  expect_equal(calls, calls_after)
})

test_that("a plan harvest records the cap it was asked for, once", {
  # The cells are bound into one set, which carries the cap of this call. A
  # checkpoint written under a wider cap is served trimmed to this one, so the
  # set still holds no cell larger than the cap it records.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(mock_corpus(total = 5L))
  plan <- scopus_plan("x", years = 2019:2020, partition = "year")

  wide <- scopus_fetch_plan(plan, max_results = 3, cache_dir = cache)
  expect_equal(attr(wide, "max_results"), 3)
  narrow <- scopus_fetch_plan(plan, max_results = 2, cache_dir = cache)
  expect_equal(attr(narrow, "max_results"), 2)
  expect_equal(attr(narrow, "cell_totals")$n_records, c(2L, 2L))
  expect_null(attr(scopus_fetch_plan(plan), "max_results"))
})

test_that("a cap that never bit leaves the checkpoint usable for any request", {
  # The cell held fewer records than its cap, so nothing was truncated and a
  # later uncapped request must not spend quota refetching it.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 3L)(req)
  })
  plan <- scopus_plan("x", years = 2020, partition = "year")

  scopus_fetch_plan(plan, max_results = 25, cache_dir = cache, resume = TRUE)
  after_first <- calls
  expect_equal(nrow(scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)), 3L)
  expect_equal(calls, after_first)
})

test_that("a checkpoint from a different view or page size is refetched", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(mock_corpus(total = 1L))

  scopus_fetch_plan(scopus_plan("x", years = 2020, partition = "year"),
                    cache_dir = cache, resume = TRUE)
  expect_warning(
    scopus_fetch_plan(
      scopus_plan("x", years = 2020, partition = "year", page_size = 10),
      cache_dir = cache, resume = TRUE
    ),
    class = "scopus_warning_cache_mismatch"
  )
})

test_that("a half-written checkpoint is refetched rather than aborting the run", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(mock_corpus(total = 2L))
  plan <- scopus_plan("x", years = 2020, partition = "year")
  scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)

  # What an interrupted or killed run leaves behind.
  file <- list.files(cache, pattern = "^cell-", full.names = TRUE)
  bytes <- readBin(file, "raw", file.size(file))
  writeBin(bytes[seq_len(length(bytes) %/% 2L)], file)

  expect_warning(
    recs <- scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE),
    class = "scopus_warning_cache_unreadable"
  )
  expect_equal(nrow(recs), 2L)

  # The damaged checkpoint has been replaced, so the next resume is clean.
  expect_silent(scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE))
})

test_that("a half-written abstract checkpoint is retrieved again, not served or fatal", {
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_abstract(list(`prism:doi` = mock_request_doi(req), `dc:title` = "Kept"))
  })
  ids <- c("10.1/a", "10.1/b")
  scopus_abstract(ids, cache_dir = cache, resume = TRUE)
  expect_equal(calls, 2L)

  # What an interrupted or killed run leaves behind, for the first identifier.
  file <- list.files(cache, pattern = "^id-.*10_1_a", full.names = TRUE)
  expect_length(file, 1L)
  bytes <- readBin(file, "raw", file.size(file))
  writeBin(bytes[seq_len(length(bytes) %/% 2L)], file)

  expect_warning(
    ab <- scopus_abstract(ids, cache_dir = cache, resume = TRUE),
    class = "scopus_warning_cache_unreadable"
  )
  # Only the damaged checkpoint is requested again, and the batch is whole.
  expect_equal(calls, 3L)
  expect_equal(attr(ab, "n_requests"), 1L)
  expect_equal(ab$id, ids)
  expect_equal(ab$title, c("Kept", "Kept"))

  # The damaged checkpoint has been replaced, so the next resume is clean.
  expect_silent(scopus_abstract(ids, cache_dir = cache, resume = TRUE))
  expect_equal(calls, 3L)
})

test_that("a checkpoint is written whole or not at all", {
  # The temp file the atomic write uses must not be left behind, and must never
  # be mistaken for a checkpoint.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(mock_corpus(total = 1L))
  scopus_fetch_plan(scopus_plan("x", years = 2019:2020, partition = "year"),
                    cache_dir = cache, resume = TRUE)
  expect_setequal(list.files(cache), c("cell-001-2019.rds", "cell-002-2020.rds"))
})

test_that("a cache_dir that is not a directory is refused before any request", {
  # A file in its place used to cost the cell's requests, and then the records,
  # to an untyped "cannot open the connection" when the checkpoint was saved.
  local_scopus_test_env()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 2L)(req)
  })
  file <- withr::local_tempfile()
  writeLines("not a directory", file)
  plan <- scopus_plan("x", years = 2020L, partition = "year")

  err <- expect_error(scopus_fetch_plan(plan, cache_dir = file),
                      class = "scopus_error_bad_input")
  expect_s3_class(err, "scopus_error")
  expect_match(conditionMessage(err), "is not a directory and could not be created",
               fixed = TRUE)
  expect_equal(calls, 0L)
  expect_error(scopus_fetch_plan(plan, cache_dir = ""), class = "scopus_error_bad_input")
  expect_equal(calls, 0L)
})

test_that("a directory that cannot be written is refused before any request", {
  # The probe writes a file, since ?file.access advises trying the operation.
  # Windows ignores a read-only mode on a directory, and root ignores modes
  # altogether, so the test skips wherever the directory still takes a file.
  local_scopus_test_env()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 2L)(req)
  })
  cache <- withr::local_tempdir()
  Sys.chmod(cache, "0555")
  withr::defer(Sys.chmod(cache, "0755"))
  probe <- file.path(cache, "probe")
  if (isTRUE(suppressWarnings(file.create(probe)))) {
    unlink(probe)
    skip("This platform lets a read-only directory be written.")
  }

  err <- expect_error(
    scopus_fetch_plan(scopus_plan("x", years = 2020L), cache_dir = cache),
    class = "scopus_error_bad_input"
  )
  expect_match(conditionMessage(err), "no file could be created in", fixed = TRUE)
  expect_equal(calls, 0L)
  expect_length(list.files(cache, all.files = TRUE, no.. = TRUE), 0L)
})

test_that("a checkpoint that cannot be written warns and keeps the cell's records", {
  # A directory where the checkpoint belongs defeats both the rename and the
  # direct write on every platform, as a full disk or a lost permission would.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(mock_corpus(total = 2L))
  plan <- scopus_plan("x", years = 2019:2020, partition = "year")
  blocked <- scopusflow:::scopus_cell_cache_name(plan[1, ])
  dir.create(file.path(cache, blocked))

  caught <- list()
  recs <- withCallingHandlers(
    scopus_fetch_plan(plan, cache_dir = cache, resume = FALSE),
    warning = function(w) {
      caught[[length(caught) + 1L]] <<- w
      invokeRestart("muffleWarning")
    }
  )
  expect_length(caught, 1L)
  expect_s3_class(caught[[1]], "scopus_warning_cache_unwritable")
  expect_match(conditionMessage(caught[[1]]), blocked, fixed = TRUE)
  expect_equal(nrow(recs), 4L)
  expect_equal(attr(recs, "cell_totals")$n_records, c(2L, 2L))
  expect_equal(attr(recs, "total_results"), 4)
  # The other cell is checkpointed as usual, and no temporary file is left.
  expect_setequal(list.files(cache), c(blocked, "cell-002-2020.rds"))
})

test_that("scopus_fetch_plan validates its inputs", {
  local_scopus_test_env()
  expect_error(scopus_fetch_plan(list()), class = "scopus_error_bad_input")
})

test_that("scopus_fetch_plan(view = 'COMPLETE') carries authkeywords through", {
  local_scopus_test_env()
  entries <- list(list(`prism:doi` = "10.1/a", authkeywords = "graphene | supercapacitor"))
  httr2::local_mocked_responses(function(req) mock_search_results(entries, total = 1L))
  plan <- scopus_plan("x", years = 2020, view = "COMPLETE")
  recs <- scopus_fetch_plan(plan)
  expect_true("authkeywords" %in% names(recs))
  expect_equal(recs$authkeywords, "graphene | supercapacitor")
})

test_that("resuming a cache written without authkeywords does not error", {
  # Simulates upgrading scopusflow mid-harvest: an older cached cell lacks the
  # authkeywords column and the manifest, while a newly fetched cell has both.
  # That older cell also predates the COMPLETE author list, so it is fetched
  # again, where it used to be bound in as it stood.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  old_cell <- scopus_records(list(entry = list(list(`prism:doi` = "10.1/old"))))
  saveRDS(old_cell, file.path(cache, "cell-001-2019.rds"))

  entries <- list(list(`prism:doi` = "10.1/new", authkeywords = "graphene"))
  httr2::local_mocked_responses(function(req) mock_search_results(entries, total = 1L))
  plan <- scopus_plan("x", years = 2019:2020, partition = "year", view = "COMPLETE")

  expect_warning(
    recs <- scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE),
    class = "scopus_warning_cache_mismatch"
  )
  expect_equal(nrow(recs), 2L)
  expect_equal(recs$authkeywords, c("graphene", "graphene"))

  # Sets whose columns differ still bind, the missing column filled with NA.
  mixed <- scopus_combine(old_cell, recs)
  expect_true(is.na(mixed$authkeywords[mixed$doi == "10.1/old"]))
  expect_equal(mixed$authkeywords[mixed$doi == "10.1/new"], c("graphene", "graphene"))
})

test_that("a COMPLETE checkpoint from before the author list was read is refetched once", {
  # Such a checkpoint holds first authors under COMPLETE, the defect the author
  # list fixes, and serving it would carry the defect into every resumed
  # harvest. Its manifest lacks records_schema, or it has no manifest at all.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  fx <- complete_authors_fixture()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_search_results(list(fx$entry), total = 1L)
  })
  plan <- scopus_plan("x", years = 2020, view = "COMPLETE")
  scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)
  file <- list.files(cache, pattern = "^cell-", full.names = TRUE)

  # What 0.4.0 wrote for the same cell: the first author alone, and a manifest
  # without the schema.
  old <- readRDS(file)
  old$authors <- "Cong L."
  meta <- attr(old, "cache_meta")
  meta$records_schema <- NULL
  attr(old, "cache_meta") <- meta
  saveRDS(old, file)

  expect_warning(
    recs <- scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE),
    "before COMPLETE-view records carried the author list", fixed = TRUE,
    class = "scopus_warning_cache_mismatch"
  )
  expect_equal(calls, 2L)
  expect_identical(recs$authors, fx$expected_authors)

  # The checkpoint written in its place is served from then on.
  expect_no_warning(again <- scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE))
  expect_equal(calls, 2L)
  expect_identical(again$authors, fx$expected_authors)

  # A checkpoint without a manifest, as releases before 0.4.0 wrote, is
  # refetched too.
  bare <- readRDS(file)
  attr(bare, "cache_meta") <- NULL
  saveRDS(bare, file)
  expect_warning(scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE),
                 class = "scopus_warning_cache_mismatch")
  expect_equal(calls, 3L)
})

test_that("a STANDARD checkpoint from before the schema was recorded is still served", {
  # dc:creator was always the right reading of a STANDARD record, so these
  # checkpoints cost no quota.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 2L)(req)
  })
  plan <- scopus_plan("x", years = 2020)
  scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)
  file <- list.files(cache, pattern = "^cell-", full.names = TRUE)
  old <- readRDS(file)
  meta <- attr(old, "cache_meta")
  meta$records_schema <- NULL
  attr(old, "cache_meta") <- meta
  attr(old, "view") <- NULL
  saveRDS(old, file)

  expect_no_warning(recs <- scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE))
  expect_equal(calls, 1L)
  expect_equal(nrow(recs), 2L)
  # The records predate the view attribute, and the manifest, checked against
  # the cell, still names the view they were fetched under.
  expect_identical(attr(recs, "view"), "STANDARD")
})

test_that("a retrieval records the view it was fetched under", {
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 2L))
  expect_identical(attr(scopus_fetch("x"), "view"), "STANDARD")
  expect_identical(attr(scopus_fetch("x", view = "COMPLETE"), "view"), "COMPLETE")
  plan <- scopus_plan("x", years = 2019:2020, partition = "year", view = "COMPLETE")
  expect_identical(attr(scopus_fetch_plan(plan), "view"), "COMPLETE")

  httr2::local_mocked_responses(mock_cursor_corpus(total = 2L))
  expect_identical(attr(scopus_fetch("x", cursor = TRUE), "view"), "STANDARD")
})

test_that("a combined set keeps its view only where every part records the same one", {
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 1L))
  standard <- scopus_fetch("x")
  complete <- scopus_fetch("x", view = "COMPLETE")
  expect_identical(attr(scopus_combine(standard, standard, dedupe = TRUE), "view"),
                   "STANDARD")
  expect_null(attr(scopus_combine(standard, complete), "view"))
  # A part that records no view leaves the whole without one, as a part that
  # cannot be dated leaves it undated.
  unrecorded <- standard
  attr(unrecorded, "view") <- NULL
  expect_null(attr(scopus_combine(standard, unrecorded), "view"))
})

test_that("a combined harvest is dated by its oldest cell", {
  # A resumed harvest can span days, so the combined set is only as fresh as
  # the earliest cell that went into it.
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 1L))
  plan <- scopus_plan("x", years = 2019:2020, partition = "year")

  cells <- lapply(1:2, function(i) scopus_fetch("x"))
  attr(cells[[1]], "retrieved_at") <- as.POSIXct("2024-01-02 03:04:05", tz = "UTC")
  attr(cells[[2]], "retrieved_at") <- as.POSIXct("2024-06-07 08:09:10", tz = "UTC")
  attr(cells[[1]], "scopusflow_version") <- "0.1.0"
  attr(cells[[2]], "scopusflow_version") <- "0.3.0"

  bound <- scopusflow:::scopus_bind_records(cells)
  expect_equal(attr(bound, "retrieved_at"),
               as.POSIXct("2024-01-02 03:04:05", tz = "UTC"))
  expect_equal(attr(bound, "scopusflow_version"), c("0.1.0", "0.3.0"))

  # A cell that cannot be dated, as a checkpoint written before these
  # attributes existed cannot, must leave the whole set undated rather than
  # letting it claim a time later than one of its own cells.
  attr(cells[[1]], "retrieved_at") <- NULL
  attr(cells[[1]], "scopusflow_version") <- NULL
  partial <- scopusflow:::scopus_bind_records(cells)
  expect_null(attr(partial, "retrieved_at"))
  expect_null(attr(partial, "scopusflow_version"))

  # And an ordinary run carries a single, current stamp through the plan.
  recs <- scopus_fetch_plan(plan)
  expect_s3_class(attr(recs, "retrieved_at"), "POSIXct")
  expect_equal(attr(recs, "scopusflow_version"),
               as.character(utils::packageVersion("scopusflow")))
})

test_that("a combined harvest also records when its latest cell was retrieved", {
  # PRISMA-S item 13 asks for the date of the last search, which the earliest
  # stamp alone cannot give for a harvest resumed over several days.
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 1L))
  utc <- function(x) as.POSIXct(x, tz = "UTC")
  cells <- lapply(1:3, function(i) scopus_fetch("x"))
  attr(cells[[1]], "retrieved_at") <- utc("2024-01-02 03:04:05")
  attr(cells[[1]], "retrieved_until") <- utc("2024-01-02 03:04:05")
  # A cell written before retrieved_until existed counts by its one stamp.
  attr(cells[[2]], "retrieved_at") <- utc("2024-06-07 08:09:10")
  attr(cells[[2]], "retrieved_until") <- NULL
  attr(cells[[3]], "retrieved_at") <- utc("2024-03-01 00:00:00")
  attr(cells[[3]], "retrieved_until") <- utc("2024-03-02 00:00:00")

  bound <- scopusflow:::scopus_bind_records(cells)
  expect_equal(attr(bound, "retrieved_at"), utc("2024-01-02 03:04:05"))
  expect_equal(attr(bound, "retrieved_until"), utc("2024-06-07 08:09:10"))

  # Both go when any cell cannot be dated, as the earliest always did.
  attr(cells[[1]], "retrieved_at") <- NULL
  attr(cells[[1]], "retrieved_until") <- NULL
  partial <- scopusflow:::scopus_bind_records(cells)
  expect_null(attr(partial, "retrieved_at"))
  expect_null(attr(partial, "retrieved_until"))

  # A merge takes the same rule, so a baseline and its update keep both dates.
  merged <- scopus_combine(cells[[2]], cells[[3]])
  expect_equal(attr(merged, "retrieved_at"), utc("2024-03-01 00:00:00"))
  expect_equal(attr(merged, "retrieved_until"), utc("2024-06-07 08:09:10"))
})

test_that("the managed cache directory is under R_user_dir and clearable", {
  # Redirect the managed cache into a temporary location for the test.
  tmp <- withr::local_tempdir()
  withr::local_envvar(R_USER_CACHE_DIR = tmp)

  expect_match(scopus_cache_dir(), "scopusflow", fixed = TRUE)
  dir <- scopus_cache_dir(create = TRUE)
  writeLines("x", file.path(dir, "marker.txt"))
  expect_true(file.exists(file.path(dir, "marker.txt")))
  scopus_cache_clear()
  expect_false(dir.exists(dir))
})

test_that("a plan carries its per-cell accounting onto the result", {
  local_scopus_test_env()
  httr2::local_mocked_responses(mock_corpus(total = 2L))
  plan <- scopus_plan("x", years = 2018:2020, partition = "year")
  recs <- scopus_fetch_plan(plan)

  cells <- attr(recs, "cell_totals")
  expect_s3_class(cells, "tbl_df")
  expect_equal(cells$cell, 1:3)
  expect_equal(cells$date, as.character(2018:2020))
  expect_equal(cells$n_records, rep(2L, 3))
  expect_equal(cells$reported_total, rep(2, 3))
  expect_equal(attr(recs, "total_results"), 6)
  expect_equal(attr(recs, "paging"), "offset")
})

test_that("a resumed harvest keeps each cell's total, time and version", {
  # The checkpoint holds the cell's attributes, so a resumed harvest is dated
  # and its completeness stated as if it had run at once. The Python twin
  # restores the same three from its checkpoint manifests.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_corpus(total = 2L)(req)
  })
  plan <- scopus_plan("x", years = 2019:2020, partition = "year")
  first <- scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)
  after_first <- calls

  resumed <- scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)
  expect_equal(calls, after_first)
  expect_equal(attr(resumed, "cell_totals")$reported_total, c(2, 2))
  expect_equal(attr(resumed, "total_results"), 4)
  expect_equal(attr(resumed, "retrieved_at"), attr(first, "retrieved_at"))
  expect_s3_class(attr(resumed, "retrieved_until"), "POSIXct")
  expect_equal(attr(resumed, "retrieved_until"), attr(first, "retrieved_until"))
  expect_identical(attr(resumed, "scopusflow_version"),
                   attr(first, "scopusflow_version"))
})

test_that("a harvest resumed from cells fetched on different days spans them", {
  # Each checkpoint keeps the time its cell was retrieved, so a harvest whose
  # cells were fetched a week apart is dated from the first to the last. The
  # Python twin dates one from its manifests in the same way. A checkpoint
  # written before retrieved_until existed counts by its one stamp.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(mock_corpus(total = 2L))
  plan <- scopus_plan("x", years = 2019:2020, partition = "year")
  scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)

  restamp <- function(i, at, until = NULL) {
    path <- file.path(cache, scopusflow:::scopus_cell_cache_name(plan[i, ]))
    cell <- readRDS(path)
    attr(cell, "retrieved_at") <- as.POSIXct(at, tz = "UTC")
    attr(cell, "retrieved_until") <- if (!is.null(until)) as.POSIXct(until, tz = "UTC")
    saveRDS(cell, path)
  }
  restamp(1L, "2026-07-20 09:00:00", "2026-07-20 09:00:00")
  restamp(2L, "2026-07-27 16:30:00")

  resumed <- scopus_fetch_plan(plan, cache_dir = cache, resume = TRUE)
  expect_equal(attr(resumed, "retrieved_at"),
               as.POSIXct("2026-07-20 09:00:00", tz = "UTC"))
  expect_equal(attr(resumed, "retrieved_until"),
               as.POSIXct("2026-07-27 16:30:00", tz = "UTC"))
  record <- format(scopus_search_report(resumed), style = "report")
  expect_true(grepl("Date searched: 2026-07-20 09:00:00 UTC to 2026-07-27 16:30:00 UTC\n",
                    record, fixed = TRUE))
  expect_true(grepl("13 Dates of searches. Last searched on 2026-07-27 16:30:00 UTC;",
                    record, fixed = TRUE))
})

test_that("an overall total is claimed only when every cell reported one", {
  local_scopus_test_env()
  # The second cell's response omits the total, as a non-conforming or partial
  # response can; summing the rest would understate the search.
  httr2::local_mocked_responses(function(req) {
    q <- httr2::url_parse(req$url)$query
    if (identical(q$date, "2019")) {
      entries <- if (identical(q$start, "0")) mock_entries(2L) else list()
      return(mock_json_response(list(`search-results` = list(entry = entries))))
    }
    mock_corpus(total = 2L)(req)
  })
  recs <- scopus_fetch_plan(scopus_plan("x", years = 2018:2019, partition = "year"))
  expect_equal(nrow(recs), 4L)
  totals <- attr(recs, "cell_totals")$reported_total
  expect_equal(totals[1], 2)
  expect_true(is.na(totals[2]))
  expect_true(is.na(attr(recs, "total_results")))
})

test_that("a cell shorter than the API reported warns", {
  local_scopus_test_env()
  # Ten records are claimed and two are served, which is what a truncated or
  # refused download looks like from the inside: the first page is short and
  # the next is empty, while the reported total stays at ten.
  page <- 0L
  httr2::local_mocked_responses(function(req) {
    page <<- page + 1L
    entries <- if (page == 1L) mock_entries(2L) else list(list(error = "Result set was empty"))
    mock_search_results(entries, total = 10L)
  })
  expect_warning(
    scopus_fetch_plan(scopus_plan("x", years = 2019L)),
    "Cell 1 retrieved 2 record(s), but the Scopus API reports 10 for this query",
    fixed = TRUE,
    class = "scopus_warning_shortfall"
  )

  # A cell stopped by max_results is short by request, not by failure.
  page <- 0L
  expect_no_warning(
    scopus_fetch_plan(scopus_plan("x", years = 2019L), max_results = 2)
  )
})

test_that("a short cell served from its checkpoint warns again, and is not fetched again", {
  # A checkpoint of 2 records of 10 used to be served as a finished cell,
  # without a word that eight were missing.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    start <- httr2::url_parse(req$url)$query$start
    entries <- if (identical(start, "0")) mock_entries(2L) else {
      list(list(error = "Result set was empty"))
    }
    mock_search_results(entries, total = 10L)
  })
  plan <- scopus_plan("x", years = 2019L)
  first <- expect_warning(scopus_fetch_plan(plan, cache_dir = cache),
                          class = "scopus_warning_shortfall")
  expect_no_match(conditionMessage(first), "checkpoint", fixed = TRUE)
  spent <- calls

  again <- expect_warning(recs <- scopus_fetch_plan(plan, cache_dir = cache),
                          class = "scopus_warning_shortfall")
  expect_equal(calls, spent)
  expect_equal(nrow(recs), 2L)
  # The same words as when it was fetched, then the file to delete.
  file <- file.path(cache, "cell-001-2019.rds")
  expect_identical(
    conditionMessage(again),
    paste0(conditionMessage(first), " The cell was served from the checkpoint ", file,
           ". Delete that file to fetch the cell again.")
  )

  # A caller who asks for no more than the checkpoint holds has it in full.
  expect_no_warning(scopus_fetch_plan(plan, max_results = 2, cache_dir = cache))
  expect_equal(calls, spent)

  # Deleting the file fetches the cell again.
  unlink(file)
  httr2::local_mocked_responses(mock_corpus(total = 10L))
  whole <- expect_no_warning(scopus_fetch_plan(plan, cache_dir = cache))
  expect_equal(nrow(whole), 10L)
  expect_no_warning(scopus_fetch_plan(plan, cache_dir = cache))
})

test_that("a cell cut at the offset ceiling keeps its warnings when it is resumed", {
  # Fetching it again would stop at the same record, so neither warning offers
  # that, and no request is spent.
  local_scopus_test_env()
  withr::local_options(scopusflow.hard_cap = 400L)
  cache <- withr::local_tempdir()
  plan <- scopus_plan("x", years = 2021L, partition = "year")
  collect <- function(expr) {
    seen <- list()
    withCallingHandlers(expr, warning = function(w) {
      seen[[length(seen) + 1L]] <<- w
      invokeRestart("muffleWarning")
    })
    stats::setNames(vapply(seen, conditionMessage, character(1)),
                    vapply(seen, function(w) class(w)[1L], character(1)))
  }
  httr2::local_mocked_responses(mock_corpus(total = 1000L))
  fetched <- collect(scopus_fetch_plan(plan, cache_dir = cache))
  expect_named(fetched, c("scopus_warning_capped", "scopus_warning_shortfall"))
  httr2::local_mocked_responses(function(req) stop("no request expected"))
  expect_identical(collect(scopus_fetch_plan(plan, cache_dir = cache)), fetched)

  # So does one whose response gave no total.
  cache <- withr::local_tempdir()
  httr2::local_mocked_responses(function(req) {
    count <- as.integer(httr2::url_parse(req$url)$query$count)
    mock_json_response(list(`search-results` = list(entry = mock_entries(count))))
  })
  fetched <- collect(scopus_fetch_plan(plan, cache_dir = cache))
  expect_named(fetched, "scopus_warning_capped")
  httr2::local_mocked_responses(function(req) stop("no request expected"))
  expect_identical(collect(scopus_fetch_plan(plan, cache_dir = cache)), fetched)
})

test_that("an offset-paged plan cell stops at the ceiling and the warning names cursor = TRUE", {
  # The cell is already a single year, so advice to partition by year would
  # send the caller round in a circle.
  local_scopus_test_env()
  withr::local_options(scopusflow.hard_cap = 400L)
  httr2::local_mocked_responses(mock_paged_corpus(total = 1000L))
  plan <- scopus_plan("x", years = 2021L, partition = "year")

  capped <- expect_warning(
    shortfall <- expect_warning(
      recs <- scopus_fetch_plan(plan),
      class = "scopus_warning_shortfall"
    ),
    class = "scopus_warning_capped"
  )
  expect_equal(nrow(recs), 400L)
  expect_identical(attr(recs, "paging"), "offset")
  expect_match(conditionMessage(capped),
               "Use scopus_fetch_plan(plan, cursor = TRUE) to retrieve the whole cell.",
               fixed = TRUE)
  expect_false(grepl("partition", conditionMessage(capped), fixed = TRUE))
  # The shortfall wording is shared with the Python twin and stays as it was.
  expect_match(conditionMessage(shortfall),
               "Cell 1 retrieved 400 record(s), but the Scopus API reports 1000",
               fixed = TRUE)

  # scopus_fetch() keeps its own advice, since a single query can be split.
  outside <- expect_warning(scopus_fetch("x"), class = "scopus_warning_capped")
  expect_match(conditionMessage(outside), "Use scopus_fetch(cursor = TRUE)", fixed = TRUE)
})

test_that("cursor = TRUE retrieves a plan cell above the offset ceiling whole", {
  local_scopus_test_env()
  withr::local_options(scopusflow.hard_cap = 400L)
  httr2::local_mocked_responses(mock_paged_corpus(total = 1000L))
  plan <- scopus_plan("x", years = 2021L, partition = "year")

  recs <- expect_no_warning(scopus_fetch_plan(plan, cursor = TRUE))
  expect_equal(nrow(recs), 1000L)
  expect_equal(recs$entry_number, 1:1000)
  expect_identical(attr(recs, "paging"), "cursor")
  expect_equal(attr(recs, "cell_totals")$n_records, 1000L)
  expect_equal(attr(recs, "total_results"), 1000)
})

test_that("a checkpoint answers only the paging mode it was fetched under", {
  # The two modes return different records for a cell above the ceiling, and
  # a different order below it, and the search record states the mode.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  corpus <- mock_paged_corpus(total = 3L)
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    corpus(req)
  })
  plan <- scopus_plan("x", years = 2020L, partition = "year")

  scopus_fetch_plan(plan, cache_dir = cache)
  expect_equal(calls, 1L)
  switched <- expect_warning(
    recs <- scopus_fetch_plan(plan, cache_dir = cache, cursor = TRUE),
    class = "scopus_warning_cache_mismatch"
  )
  expect_equal(calls, 2L)
  expect_identical(attr(recs, "paging"), "cursor")
  # This plan wrote the checkpoint, under the other mode, so the warning says
  # so and gives no advice about cache directories, which a caller following
  # the capped warning's advice would otherwise read in every cell.
  expect_match(conditionMessage(switched),
               "was fetched under offset paging, not the cursor paging asked for",
               fixed = TRUE)
  expect_false(grepl("cache_dir", conditionMessage(switched), fixed = TRUE))

  # The checkpoint written in its place serves cursor requests from then on,
  # and is a miss for an offset request in turn.
  resumed <- expect_no_warning(scopus_fetch_plan(plan, cache_dir = cache, cursor = TRUE))
  expect_equal(calls, 2L)
  expect_identical(attr(resumed, "paging"), "cursor")
  back <- expect_warning(scopus_fetch_plan(plan, cache_dir = cache),
                         class = "scopus_warning_cache_mismatch")
  expect_equal(calls, 3L)
  expect_match(conditionMessage(back),
               "was fetched under cursor paging, not the offset paging asked for",
               fixed = TRUE)

  # Another plan's checkpoint in the other mode is still another plan's.
  other <- scopus_plan("y", years = 2020L, partition = "year")
  foreign <- expect_warning(scopus_fetch_plan(other, cache_dir = cache, cursor = TRUE),
                            class = "scopus_warning_cache_mismatch")
  expect_equal(calls, 4L)
  expect_match(conditionMessage(foreign), "Give each plan its own cache_dir.",
               fixed = TRUE)
})

test_that("a checkpoint that records no paging mode counts as offset-paged", {
  # scopus_fetch_plan() paged by offset alone until it gained `cursor`, so a
  # manifest written before then, or a checkpoint without one, describes an
  # offset-paged cell.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  calls <- 0L
  corpus <- mock_paged_corpus(total = 2L)
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    corpus(req)
  })
  plan <- scopus_plan("x", years = 2020L, partition = "year")
  scopus_fetch_plan(plan, cache_dir = cache)
  file <- list.files(cache, pattern = "^cell-", full.names = TRUE)
  expect_identical(attr(readRDS(file), "cache_meta")$paging, "offset")

  for (strip in c("paging", "manifest")) {
    old <- readRDS(file)
    if (strip == "paging") {
      meta <- attr(old, "cache_meta")
      meta$paging <- NULL
      attr(old, "cache_meta") <- meta
    } else {
      attr(old, "cache_meta") <- NULL
    }
    saveRDS(old, file)
    before <- calls
    expect_no_warning(scopus_fetch_plan(plan, cache_dir = cache))
    expect_equal(calls, before)
    switched <- expect_warning(scopus_fetch_plan(plan, cache_dir = cache, cursor = TRUE),
                               class = "scopus_warning_cache_mismatch")
    expect_equal(calls, before + 1L)
    expect_match(conditionMessage(switched), "was fetched under offset paging",
                 fixed = TRUE)
    # Back to an offset checkpoint for the next round.
    expect_warning(scopus_fetch_plan(plan, cache_dir = cache),
                   class = "scopus_warning_cache_mismatch")
  }
})

test_that("a core checkpoint is refetched for the extended fields, and an extended one serves both", {
  # The extended fields change what a checkpoint holds while the search returns
  # the same records. An extended checkpoint can therefore serve a core request
  # with its extra columns dropped, while a core one lacks what an extended
  # request asks for.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  fx <- extended_fixture()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_search_results(list(fx$standard), total = 1L)
  })
  plan <- scopus_plan("screening", years = 2021L, field = "TITLE")
  file <- file.path(cache, "cell-001-2021.rds")

  core <- scopus_fetch_plan(plan, cache_dir = cache)
  expect_identical(names(core), scopusflow:::scopus_records_columns())
  expect_identical(attr(readRDS(file), "cache_meta")$fields, "core")

  # A checkpoint written before the fields were recorded counts as core, and
  # still serves a core request at no cost.
  old <- readRDS(file)
  meta <- attr(old, "cache_meta")
  meta$fields <- NULL
  attr(old, "cache_meta") <- meta
  saveRDS(old, file)
  expect_no_warning(scopus_fetch_plan(plan, cache_dir = cache))
  expect_equal(calls, 1L)

  switched <- expect_warning(
    extended <- scopus_fetch_plan(plan, cache_dir = cache, fields = "extended"),
    class = "scopus_warning_cache_mismatch"
  )
  expect_equal(calls, 2L)
  expect_match(conditionMessage(switched),
               "was fetched with the core fields, not the extended fields asked for",
               fixed = TRUE)
  expect_false(grepl("cache_dir", conditionMessage(switched), fixed = TRUE))
  expect_identical(extended$issn, "00368075")
  expect_identical(attr(readRDS(file), "cache_meta")$fields, "extended")

  # The extended checkpoint written in its place serves either request.
  again <- expect_no_warning(
    scopus_fetch_plan(plan, cache_dir = cache, fields = "extended")
  )
  expect_identical(names(again), names(extended))
  served <- expect_no_warning(scopus_fetch_plan(plan, cache_dir = cache))
  expect_equal(calls, 2L)
  expect_identical(names(served), scopusflow:::scopus_records_columns())
  expect_identical(attr(served, "view"), "STANDARD")
  expect_s3_class(attr(served, "retrieved_at"), "POSIXct")
})

test_that("an extended COMPLETE checkpoint serves a core request without its abstract", {
  # Under COMPLETE the core set already carries authkeywords, and the extended
  # set adds the abstract after the other extended columns. A core request
  # served from such a checkpoint has to lose the abstract with the rest and
  # keep authkeywords.
  local_scopus_test_env()
  cache <- withr::local_tempdir()
  fx <- extended_fixture()
  calls <- 0L
  httr2::local_mocked_responses(function(req) {
    calls <<- calls + 1L
    mock_search_results(list(fx$complete), total = 1L)
  })
  plan <- scopus_plan("screening", years = 2021L, field = "TITLE", view = "COMPLETE")
  extended <- scopus_fetch_plan(plan, cache_dir = cache, fields = "extended")
  expect_identical(names(extended), names(fx$expected$complete))

  served <- expect_no_warning(scopus_fetch_plan(plan, cache_dir = cache))
  expect_equal(calls, 1L)
  expect_identical(names(served),
                   c(scopusflow:::scopus_records_columns(), "authkeywords"))
  expect_identical(served$authkeywords, fx$expected$complete$authkeywords)
  expect_identical(attr(served, "view"), "COMPLETE")
})

test_that("scopus_fetch_plan() takes cursor as TRUE or FALSE", {
  local_scopus_test_env()
  httr2::local_mocked_responses(function(req) stop("no request was expected"))
  plan <- scopus_plan("x", years = 2020L)
  for (bad in list(NA, "yes", c(TRUE, FALSE), 1, NULL)) {
    expect_error(scopus_fetch_plan(plan, cursor = bad), class = "scopus_error_bad_input")
  }
})
