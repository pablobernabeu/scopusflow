#' Build a reproducible 'Scopus' search plan
#'
#' A plan is a fully specified, inspectable description of one or more
#' 'Scopus' queries to run. Separating the description of a search from its
#' execution makes workflows reproducible (the plan can be saved, reviewed and
#' put under version control) and lets large retrievals be partitioned, for
#' example one cell per year, so that they can be cached and resumed.
#'
#' @param query Character scalar. The search expression. Give it without a
#'   field tag when `field` is set, since the plan wraps it in that tag. A query
#'   that already carries its tags, such as one composed by [scopus_query()]
#'   with `.field`, is sent as written when `field` is `NULL`. Years given
#'   through `years` are sent as the request's separate `date` parameter, not
#'   written into the expression.
#' @param years Optional integer vector of publication years, for example
#'   `2015:2020`. When `partition = "year"`, one plan cell is created for each
#'   distinct year, so `c(2015, 2020)` searches those two years alone, as
#'   [scopus_trend()] and [scopus_compare_topics()] do. Otherwise, the plan sends
#'   one inclusive range from the earliest year to the latest, so `c(2015, 2020)`
#'   covers every year from 2015 to 2020, as in [scopus_count()],
#'   [scopus_fetch()] and [scopus_intersections()]. An empty vector places no
#'   year restriction, as `NULL` does.
#' @param field Optional character scalar naming a 'Scopus' field tag to wrap the
#'   query in, for example `"TITLE-ABS-KEY"`, `"TITLE"`, `"AUTH"` or `"AFFIL"`.
#'   When `NULL`, the query is used as given. See [scopus_field_tags()] for the
#'   common tags.
#' @param view Either `"STANDARD"` or `"COMPLETE"`. `COMPLETE` returns more
#'   fields, including an `authkeywords` column (see [scopus_records()]), but
#'   requires a subscriber entitlement and is limited to a smaller page size,
#'   which means more requests, and so more quota, for the same number of
#'   records. Even where the `COMPLETE` view itself is accessible, your
#'   account's entitlement can still leave the author keywords out (see
#'   [scopus_records()]).
#' @param page_size Integer number of records to request per page, or `NULL`
#'   (the default) to use the largest page the view allows. The 'Scopus' Search
#'   API permits up to 200 records per page for the `STANDARD` view but only 25
#'   for `COMPLETE`. Because the weekly quota is charged per request, requesting
#'   the maximum page size keeps the number of requests, and so the quota, as low
#'   as possible for a given result set. Lower it only where you have a reason to.
#' @param partition Either `"none"` (a single query cell) or `"year"` (one cell
#'   per year in `years`). Partitioning by year is the recommended way to stay
#'   under the API's hard limit of `start < 5000` for offset paging, provided
#'   that no single year matches more than 5000 records. Cursor paging, with
#'   `scopus_fetch_plan(plan, cursor = TRUE)` or `scopus_fetch(cursor = TRUE)`,
#'   has no such ceiling.
#' @return A tibble of class `scopus_plan`, one row per cell, with columns
#'   `cell`, `query` (field-wrapped), `date` (year range string or `NA`), `year`
#'   (integer or `NA`), `view` and `page_size`. Plan-level settings are stored as
#'   attributes.
#' @section Query checks:
#' `scopus_plan()`, [scopus_count()], [scopus_fetch()], [scopus_trend()],
#' [scopus_compare_topics()] and [scopus_intersections()] check each query
#' offline, before any request, and refuse three mistakes with a
#' `scopus_error_bad_input` condition. `LIMIT-TO()` and `EXCLUDE()` belong to
#' the web interface's refinement panel, and the Search API ignores them, so
#' the search would run unfiltered. Write such a limit as a search field, for
#' example `DOCTYPE(ar)`, `LANGUAGE(english)`, `SUBJAREA(PSYC)`, `SRCTYPE(j)`
#' or `PUBYEAR > 2015`. A `field` given for a query that already opens with a
#' field tag would nest one tag inside the other, which the API rejects, so
#' leave `field` as `NULL` for such a query. Brackets, quotation marks and
#' braces must balance, counting brackets inside a phrase as text.
#' `INDEXTERMS()`, which pybliometrics documents as not working through the
#' Search API, raises a `scopus_warning_query_syntax` warning. `KEY()`
#' searches the index terms together with author keywords, trade names and
#' chemical names.
#' @seealso [scopus_fetch_plan()] to execute a plan, [scopus_count()] to size it.
#' @examples
#' scopus_plan("quantum computing", years = 2015:2022, field = "TITLE-ABS-KEY")
#' scopus_plan("immunotherapy", years = 2010:2020, partition = "year")
#' @export
scopus_plan <- function(query,
                        years = NULL,
                        field = NULL,
                        view = c("STANDARD", "COMPLETE"),
                        page_size = NULL,
                        partition = c("none", "year")) {
  view <- scopus_match_arg(view, c("STANDARD", "COMPLETE"))
  partition <- scopus_match_arg(partition, c("none", "year"))
  field <- scopus_check_field(field)
  scopus_check_query(query, field)
  years <- scopus_check_years(years)
  page_size <- scopus_resolve_page_size(page_size, view)
  if (partition == "year" && is.null(years)) {
    scopus_abort_bad_input(
      "`partition = \"year\"` requires `years` to be supplied."
    )
  }
  scopus_new_plan(query, years, field, view, page_size, partition)
}

# Build a plan from arguments already checked as scopus_plan() checks them.
# scopus_fetch() attaches the plan it ran through this, since its own checks
# have run by then, and a second scopus_check_query() would repeat any warning
# the query raised. A query picked out of a named vector carries its name, which
# is no part of the search and would keep the plan from matching the
# checkpoints it wrote, so the name is dropped.
scopus_new_plan <- function(query, years, field, view, page_size, partition) {
  query <- unname(query)
  wrapped <- scopus_wrap_field(query, field)

  if (partition == "year") {
    yrs <- sort(unique(years))
    cells <- tibble::tibble(
      cell = seq_along(yrs),
      query = wrapped,
      date = as.character(yrs),
      year = as.integer(yrs),
      view = view,
      page_size = page_size
    )
  } else {
    date <- if (is.null(years)) NA_character_ else scopus_year_range(years)
    cells <- tibble::tibble(
      cell = 1L,
      query = wrapped,
      date = date,
      year = NA_integer_,
      view = view,
      page_size = page_size
    )
  }

  structure(
    cells,
    class = c("scopus_plan", class(tibble::tibble())),
    base_query = query,
    field = field,
    view = view,
    page_size = page_size,
    partition = partition
  )
}

#' @rdname scopus_plan
#' @param x An object to test or print.
#' @return `is_scopus_plan()` returns a length-one logical.
#' @export
is_scopus_plan <- function(x) {
  inherits(x, "scopus_plan")
}

#' @export
print.scopus_plan <- function(x, ...) {
  scopus_print_line(
    "{.cls scopus_plan} ({nrow(x)} cell{?s}, view {.val {attr(x, 'view')}}, ",
    "partition {.val {attr(x, 'partition')}})"
  )
  NextMethod()
  invisible(x)
}

# Input validation helpers --------------------------------------------------

# `field` is the normalised tag the query will be wrapped in, or NULL. The
# offline checks are described in scopus_query_problems() (R/query.R). The
# first error found is raised, and a warning is issued only for a query that
# raises none.
scopus_check_query <- function(query, field = NULL, call = rlang::caller_env()) {
  if (!is.character(query) || length(query) != 1L || is.na(query) || !nzchar(scopus_trim(query))) {
    scopus_abort_bad_input(
      "`query` must be a single, non-empty character string.",
      call = call
    )
  }
  problems <- scopus_query_problems(query, field)
  errors <- problems[problems$level == "error", , drop = FALSE]
  if (nrow(errors) > 0L) {
    scopus_abort_bad_input(errors$message[1L], problem = errors$code[1L], call = call)
  }
  for (i in which(problems$level == "warning")) {
    rlang::warn(
      problems$message[i],
      class = "scopus_warning_query_syntax",
      problem = problems$code[i]
    )
  }
  invisible(query)
}

# A logical argument must be TRUE or FALSE. isTRUE() reads "TRUE", 1 and NA
# alike as FALSE, so scopus_fetch(cursor = "TRUE") paged by offset under the
# ceiling the caller meant to lift, and `if` or `&&` on any other value died
# on a base error that a handler for scopus_error could not catch.
scopus_check_flag <- function(x, arg, call = rlang::caller_env()) {
  if (!is.logical(x) || length(x) != 1L || is.na(x)) {
    scopus_abort_bad_input(sprintf("`%s` must be `TRUE` or `FALSE`.", arg),
                           call = call)
  }
  invisible(x)
}

scopus_check_field <- function(field, call = rlang::caller_env()) {
  if (is.null(field)) {
    return(NULL)
  }
  if (!is.character(field) || length(field) != 1L || is.na(field) || !nzchar(field)) {
    scopus_abort_bad_input(
      "`field` must be `NULL` or a single character field tag (e.g. \"TITLE-ABS-KEY\").",
      call = call
    )
  }
  field <- toupper(scopus_trim(field))
  if (!grepl("^[A-Z-]+$", field)) {
    scopus_abort_bad_input(
      "`field` must contain only letters and hyphens (e.g. \"TITLE-ABS-KEY\").",
      call = call
    )
  }
  field
}

scopus_check_years <- function(years, call = rlang::caller_env()) {
  if (is.null(years)) {
    return(NULL)
  }
  if (!is.numeric(years) || anyNA(years) || any(years != floor(years))) {
    scopus_abort_bad_input(
      "`years` must be `NULL` or a vector of whole numbers (e.g. 2015:2020).",
      call = call
    )
  }
  # An empty vector places no year restriction, as NULL does and as the Python
  # twin reads an empty list. A date range built from its empty minimum and
  # maximum died on an untyped formatting error, and the functions that
  # count each year refuse NULL with a typed error of their own.
  if (length(years) == 0L) {
    return(NULL)
  }
  # Compared before it is converted: as.integer() turns Inf, or a number past
  # the 32-bit range, into NA, and the comparison would then die on an untyped
  # error.
  if (any(years < 1700) || any(years > 2200)) {
    scopus_abort_bad_input(
      "`years` must lie within a plausible publication range (1700-2200).",
      call = call
    )
  }
  as.integer(years)
}

# The Scopus Search API page-size ceiling, which depends on the view:
# 200 records per request for STANDARD, 25 for COMPLETE.
scopus_view_max <- function(view) {
  if (identical(view, "COMPLETE")) 25L else 200L
}

# Resolve page_size: NULL means "use the most quota-efficient page for the view".
scopus_resolve_page_size <- function(page_size, view, call = rlang::caller_env()) {
  if (is.null(page_size)) {
    return(scopus_view_max(view))
  }
  scopus_check_page_size(page_size, view, call = call)
}

scopus_check_page_size <- function(page_size, view = "STANDARD",
                                   call = rlang::caller_env()) {
  if (!is.numeric(page_size) || length(page_size) != 1L || is.na(page_size) ||
      page_size != floor(page_size)) {
    scopus_abort_bad_input(
      "`page_size` must be a single whole number or `NULL`.",
      call = call
    )
  }
  max_size <- scopus_view_max(view)
  # Compared before it is converted, as in scopus_check_years().
  if (page_size < 1 || page_size > max_size) {
    scopus_abort_bad_input(
      sprintf(
        "`page_size` must be between 1 and %d for the %s view (the 'Scopus' Search API page limit).",
        max_size, view
      ),
      call = call
    )
  }
  as.integer(page_size)
}

# Wrap a query in a field tag, e.g. TITLE-ABS-KEY(language learning). The
# entry points have already refused a tagged query given a field, through
# scopus_check_query(). The guard here covers every other caller.
scopus_wrap_field <- function(query, field, call = rlang::caller_env()) {
  if (is.null(field)) {
    return(query)
  }
  if (scopus_opens_with_tag(query)) {
    scopus_abort_bad_input(
      scopus_query_messages[["double_field"]],
      problem = "double_field",
      call = call
    )
  }
  sprintf("%s(%s)", field, query)
}

# Build a "min-max" (or "yyyy") date range string from a vector of years.
scopus_year_range <- function(years) {
  lo <- min(years)
  hi <- max(years)
  if (lo == hi) as.character(lo) else sprintf("%d-%d", lo, hi)
}
