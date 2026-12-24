make_comparison <- function() {
  cmp <- tibble::tibble(
    query = "q",
    query_type = rep(c("reference", "comparison", "comparison"), each = 3),
    abridged_query = rep(c("ref", "a", "b"), each = 3),
    year = rep(2018:2020, 3),
    n = c(10, 10, 10, 5, 6, 7, 1, 2, 3),
    reference_n = rep(10, 9),
    comparison_percentage = c(100, 100, 100, 50, 60, 70, 10, 20, 30),
    average_comparison_percentage = rep(c(100, 60, 20), each = 3)
  )
  class(cmp) <- c("scopus_comparison", class(cmp))
  cmp
}

test_that("plot_scopus_comparison returns a ggplot of the comparison topics", {
  skip_if_not_installed("ggplot2")
  p <- plot_scopus_comparison(make_comparison())
  expect_s3_class(p, "ggplot")
  expect_equal(length(unique(p$data$abridged_query)), 2L)
})

test_that("the x-axis uses whole-number year breaks", {
  skip_if_not_installed("ggplot2")
  p <- plot_scopus_comparison(make_comparison())
  b <- ggplot2::ggplot_build(p)$layout$panel_params[[1]]$x$breaks
  expect_true(all(b == round(b), na.rm = TRUE))
})

test_that("a colour-blind-safe (viridis) palette is used, not the default hue", {
  skip_if_not_installed("ggplot2")
  p <- plot_scopus_comparison(make_comparison())
  cols <- unlist(lapply(ggplot2::ggplot_build(p)$data, function(d) {
    if ("colour" %in% names(d)) unique(d$colour) else NULL
  }))
  expect_false("#F8766D" %in% cols)  # ggplot2's default 2-hue first colour
  expect_true(any(grepl("^#", cols)))
})

test_that("an uncertainty band is drawn by default and can be switched off", {
  skip_if_not_installed("ggplot2")
  has_ribbon <- function(p) {
    any(vapply(p$layers, function(l) inherits(l$geom, "GeomRibbon"), logical(1)))
  }
  expect_true(has_ribbon(plot_scopus_comparison(make_comparison())))
  expect_false(has_ribbon(plot_scopus_comparison(make_comparison(), interval = FALSE)))
})

test_that("the Wilson band is wider for smaller reference counts", {
  w_small <- scopusflow:::scopus_wilson(5, 10)
  w_large <- scopusflow:::scopus_wilson(500, 1000)
  expect_gt(w_small$upper - w_small$lower, w_large$upper - w_large$lower)
})

test_that("the Wilson band stays within 0-100 at the boundaries", {
  w0 <- scopusflow:::scopus_wilson(0, 50)    # share 0%
  w1 <- scopusflow:::scopus_wilson(50, 50)   # share 100%
  for (w in list(w0, w1)) {
    expect_gte(w$lower, 0)
    expect_lte(w$upper, 100)
    expect_lte(w$lower, w$upper)
  }
  expect_equal(w0$lower, 0)   # cannot dip below zero
  expect_equal(w1$upper, 100) # cannot exceed one hundred
})

test_that("a single-year comparison plots without error", {
  skip_if_not_installed("ggplot2")
  cmp <- tibble::tibble(
    query = "q", query_type = "comparison", abridged_query = c("a", "b"),
    year = c(2020L, 2020L), n = c(5, 3), reference_n = c(10, 10),
    comparison_percentage = c(50, 30), average_comparison_percentage = c(50, 30)
  )
  class(cmp) <- c("scopus_comparison", class(cmp))
  p <- plot_scopus_comparison(cmp)
  expect_s3_class(p, "ggplot")
  b <- ggplot2::ggplot_build(p)$layout$panel_params[[1]]$x$breaks
  expect_true(all(b == round(b), na.rm = TRUE))
})

test_that("autoplot dispatches to the same plot", {
  skip_if_not_installed("ggplot2")
  p <- ggplot2::autoplot(make_comparison())
  expect_s3_class(p, "ggplot")
})

test_that("legend/line labels can include counts", {
  skip_if_not_installed("ggplot2")
  p <- plot_scopus_comparison(make_comparison(), pub_count_in_legend = TRUE)
  expect_true(any(grepl("n =", levels(p$data$label))))
})

test_that("each count in a label is written on its own, as the Python twin writes it", {
  # format() pads a vector to its widest member, so the smaller count was
  # spaced out inside its brackets, "a (n =   1,990)", where the Python twin
  # writes "a (n = 1,990)".
  skip_if_not_installed("ggplot2")
  cmp <- make_comparison()
  cmp$n <- c(200000, 200000, 200000, 600, 690, 700, 30000, 30000, 40000)
  cmp$reference_n <- rep(200000, 9)
  cmp$comparison_percentage <- 100 * cmp$n / cmp$reference_n
  p <- plot_scopus_comparison(cmp, pub_count_in_legend = TRUE)
  expect_setequal(levels(p$data$label), c("a (n = 1,990)", "b (n = 100,000)"))
})

test_that("highlight greys the others and accents one topic", {
  skip_if_not_installed("ggplot2")
  p <- plot_scopus_comparison(make_comparison(), highlight = "a")
  cols <- unlist(lapply(ggplot2::ggplot_build(p)$data, function(d) unique(d$colour)))
  expect_true("#BB5566" %in% cols)
  expect_true("grey75" %in% cols)
})

test_that("an unknown highlight is rejected", {
  skip_if_not_installed("ggplot2")
  expect_error(plot_scopus_comparison(make_comparison(), highlight = "zzz"),
               class = "scopus_error_bad_input")
})

test_that("a year without reference records is dropped, not errored", {
  skip_if_not_installed("ggplot2")
  cmp <- make_comparison()
  cmp$reference_n[cmp$year == 2018] <- 0
  cmp$comparison_percentage[cmp$year == 2018 & cmp$query_type == "comparison"] <- NA
  expect_s3_class(plot_scopus_comparison(cmp), "ggplot")
})

test_that("plotting a non-comparison object errors", {
  skip_if_not_installed("ggplot2")
  expect_error(plot_scopus_comparison(data.frame(a = 1)),
               class = "scopus_error_bad_input")
})

test_that("the comparison caption guards the Wilson band", {
  skip_if_not_installed("ggplot2")
  p <- plot_scopus_comparison(make_comparison())
  expect_true(grepl("not a confidence interval", p$labels$caption, fixed = TRUE))
  expect_true(grepl("Source: 'Scopus'", p$labels$caption, fixed = TRUE))
})

test_that("scopus_spread_positions separates close labels in order", {
  expect_equal(scopus_spread_positions(c(10, 10.1, 10.2), 1), c(10, 11, 12))
  expect_equal(scopus_spread_positions(c(0, 5, 10), 1), c(0, 5, 10))
  out <- scopus_spread_positions(c(10.2, 10, 10.1), 1)
  expect_true(out[2] < out[3] && out[3] < out[1])
})

# A six-topic frame whose final-year shares converge tightly, so the end-labels
# must be spread apart to stay legible.
make_converging <- function(nt = 6L) {
  years <- 2015:2021
  ends <- seq(18, 21, length.out = nt)
  rows <- list()
  for (y in years) rows[[length(rows) + 1L]] <- data.frame(
    query = "r", query_type = "reference", abridged_query = "ref", year = y,
    n = 1000L, reference_n = 1000L, comparison_percentage = 100,
    average_comparison_percentage = 100)
  for (k in seq_len(nt)) for (y in years) {
    pct <- ends[k] * (0.5 + 0.5 * (y - years[1]) / (years[length(years)] - years[1]))
    rows[[length(rows) + 1L]] <- data.frame(
      query = paste0("t", k), query_type = "comparison",
      abridged_query = sprintf("topic %d", k), year = y, n = as.integer(pct * 10),
      reference_n = 1000L, comparison_percentage = pct,
      average_comparison_percentage = ends[k])
  }
  cmp <- do.call(rbind, rows)
  class(cmp) <- c("scopus_comparison", class(cmp))
  cmp
}

# Render to a headless PDF device, then read back the drawn end-label y positions
# (in npc) and the rendered text-line height, so a test can assert no overlap.
rendered_label_gaps <- function(p, height, width = 8) {
  f <- tempfile(fileext = ".pdf")
  grDevices::pdf(f, width = width, height = height)
  on.exit({grDevices::dev.off(); unlink(f)}, add = TRUE)
  grid::grid.newpage(); print(p); grid::grid.force()
  txt <- grid::grid.get("sf_endlabels_text", grep = TRUE, global = TRUE)
  if (is.null(txt)) return(NULL)
  ys <- sort(as.numeric(txt$y))                      # label positions, already npc
  nms <- grid::grid.ls(viewports = TRUE, grobs = FALSE, print = FALSE)$name
  grid::seekViewport(grep("^panel", nms, value = TRUE)[1])
  line <- grid::convertHeight(
    grid::grobHeight(grid::textGrob("Ag", gp = txt$gp)), "npc", valueOnly = TRUE)
  grid::upViewport(0)
  list(y = ys, line = line)
}

test_that("converging topics get a self-spreading end-label layer", {
  skip_if_not_installed("ggplot2")
  cmp <- make_comparison()
  cmp$comparison_percentage[cmp$year == max(cmp$year) &
                              cmp$query_type == "comparison"] <- c(20, 20.1)
  p <- plot_scopus_comparison(cmp)
  # Direct labels are one custom end-label geom (text spread at render time,
  # with no leader lines), not a build-time geom_text/geom_segment pair.
  expect_true(any(vapply(p$layers,
    function(l) inherits(l$geom, "GeomEndLabels"), logical(1))))
})

test_that("end-labels never overlap, even on a short device", {
  skip_if_not_installed("ggplot2")
  skip_if_not_installed("grid")
  p <- plot_scopus_comparison(make_converging(6L))
  # The same six converging topics overlapped at <= 3.5 in before the draw-time
  # de-collision; now each label sits at least one rendered line apart at every
  # size, including the app's short card.
  for (h in c(4.4, 3.5, 2.8)) {
    m <- rendered_label_gaps(p, h)
    expect_identical(length(m$y), 6L)
    expect_gte(min(diff(m$y)), m$line)
  }
})

test_that("the spread is deterministic at a fixed size", {
  skip_if_not_installed("ggplot2")
  skip_if_not_installed("grid")
  p <- plot_scopus_comparison(make_converging(6L))
  expect_equal(rendered_label_gaps(p, 3.5)$y, rendered_label_gaps(p, 3.5)$y)
})

test_that("a single highlighted topic draws exactly one end-label", {
  skip_if_not_installed("ggplot2")
  skip_if_not_installed("grid")
  p <- plot_scopus_comparison(make_converging(6L), highlight = "topic 3")
  m <- rendered_label_gaps(p, 3.2)
  expect_identical(length(m$y), 1L)
})

test_that("legend_inside is accepted and returns a ggplot with an in-panel legend", {
  skip_if_not_installed("ggplot2")
  p <- plot_scopus_comparison(make_comparison(), legend_inside = TRUE)
  expect_s3_class(p, "ggplot")
  # A legend replaces the direct end-labels, positioned inside the panel.
  pos <- p$theme$legend.position
  inside_pos <- identical(pos, "inside") || (is.numeric(pos) && length(pos) == 2L)
  expect_true(inside_pos)
  expect_false(any(vapply(p$layers,
    function(l) inherits(l$geom, "GeomEndLabels"), logical(1))))
})

test_that("legend_inside picks the emptiest panel corner", {
  # Points cluster in the lower-left, so the top-right corner is freest.
  corner <- scopusflow:::sf_free_corner(
    x = c(1, 1.2, 1.4), y = c(1, 1.2, 1.4),
    xlim = c(0, 10), ylim = c(0, 10)
  )
  expect_equal(corner, c(1, 1))
})

test_that("the default leaves legend_inside off (behaviour unchanged)", {
  skip_if_not_installed("ggplot2")
  p <- plot_scopus_comparison(make_comparison())
  # Few topics: direct end-labels, no legend, as before.
  expect_identical(p$theme$legend.position, "none")
})

test_that("many topics fall back to a legend instead of direct labels", {
  skip_if_not_installed("ggplot2")
  cmp <- tibble::tibble(
    query = "q",
    query_type = c(rep("reference", 2), rep("comparison", 2 * 10)),
    abridged_query = c(rep("ref", 2), rep(sprintf("t%02d", 1:10), each = 2)),
    year = c(2019, 2020, rep(c(2019, 2020), 10)),
    n = c(100, 100, rep(c(5, 6), 10)),
    reference_n = rep(100, 22),
    comparison_percentage = c(100, 100, rep(c(5, 6), 10)),
    average_comparison_percentage = c(100, 100, rep(5.5, 20))
  )
  class(cmp) <- c("scopus_comparison", class(cmp))
  p <- plot_scopus_comparison(cmp)
  expect_identical(p$theme$legend.position, "top")   # legend, not direct labels
  expect_false(any(vapply(p$layers,
    function(l) inherits(l$geom, "GeomEndLabels"), logical(1))))
})

# A comparison frame from a named list of yearly counts per topic.
frame_of <- function(counts, years, reference_n) {
  cmp <- do.call(rbind, lapply(names(counts), function(topic) {
    scopus_comparison_block("q", "comparison", topic, years, counts[[topic]],
                            reference_n)
  }))
  class(cmp) <- c("scopus_comparison", class(cmp))
  cmp
}

layer_of <- function(p, geom) {
  which(vapply(p$layers, function(l) inherits(l$geom, geom), logical(1)))
}

test_that("a single-year comparison names its topics and draws the band", {
  skip_if_not_installed("ggplot2")
  cmp <- frame_of(list(film = 135, anode = 60), 2020L, 400)
  p <- plot_scopus_comparison(cmp)
  b <- ggplot2::ggplot_build(p)
  # The labels start inside the panel, so they are on the page.
  span <- b$layout$panel_params[[1]]$x.range
  ends <- layer_of(p, "GeomEndLabels")
  expect_identical(as.character(b$data[[ends]]$label),
                   c("anode (n = 60)", "film (n = 135)"))
  expect_true(all(b$data[[ends]]$x + p$layers[[ends]]$geom_params$nudge < span[2]))
  # A ribbon over one year has no width, so the band is a bar.
  expect_length(layer_of(p, "GeomLinerange"), 1L)
  expect_length(layer_of(p, "GeomRibbon"), 0L)

  # The topics in grey are drawn as lines, which one year does not have.
  p <- plot_scopus_comparison(cmp, highlight = "film")
  b <- ggplot2::ggplot_build(p)
  points <- do.call(rbind, lapply(layer_of(p, "GeomPoint"), function(i) {
    b$data[[i]][c("y", "colour")]
  }))
  expect_identical(points$colour[order(points$y)], c("grey75", "#BB5566"))
})

test_that("each topic is named at its own last point", {
  skip_if_not_installed("ggplot2")
  cmp <- frame_of(list(alpha = c(20, 22, 25, 30), beta = c(40, 45, 50, NA)),
                  2017:2020, rep(200, 4))
  p <- plot_scopus_comparison(cmp)
  ends <- ggplot2::ggplot_build(p)$data[[layer_of(p, "GeomEndLabels")]]
  expect_identical(as.character(ends$label), c("alpha (n = 97)", "beta (n = 135)"))
  expect_equal(ends$x, c(2020, 2019))
  p <- plot_scopus_comparison(cmp, highlight = "beta")
  ends <- ggplot2::ggplot_build(p)$data[[layer_of(p, "GeomEndLabels")]]
  expect_identical(as.character(ends$label), "beta (n = 135)")
})

test_that("the caption tells a missing count from an empty reference set", {
  skip_if_not_installed("ggplot2")
  lines_of <- function(cmp) {
    strsplit(plot_scopus_comparison(cmp)$labels$caption, "\n", fixed = TRUE)[[1L]][-(1:2)]
  }
  # The topic's own count is missing, and the reference has 200 records.
  cmp <- frame_of(list(alpha = c(20, 22, 25), beta = c(40, 45, NA)), 2018:2020,
                  rep(200, 3))
  expect_identical(lines_of(cmp), "1 year-topic value omitted because a count is missing.")
  # The reference has no records in 2017 and no count in 2020.
  cmp <- frame_of(list(alpha = c(20, 0, 25, 30, 31), beta = c(40, NA, 50, NA, 50)),
                  2016:2020, c(200, 0, 200, 200, NA))
  expect_identical(lines_of(cmp),
                   c("2 year-topic values omitted for want of reference records.",
                     "3 year-topic values omitted because a count is missing."))
  expect_length(lines_of(frame_of(list(a = 1:2), 2019:2020, c(5, 5))), 0L)
})

# Where each end-label's text ends on the page, in inches from its left edge.
rendered_label_ends <- function(p, height, width) {
  f <- tempfile(fileext = ".pdf")
  grDevices::pdf(f, width = width, height = height)
  on.exit({grDevices::dev.off(); unlink(f)}, add = TRUE)
  grid::grid.newpage(); print(p); grid::grid.force()
  txt <- grid::grid.get("sf_endlabels_text", grep = TRUE, global = TRUE)
  nms <- grid::grid.ls(viewports = TRUE, grobs = FALSE, print = FALSE)$name
  grid::seekViewport(grep("^panel", nms, value = TRUE)[1])
  left <- grid::current.transform()[3, 1] +
    grid::convertX(txt$x, "in", valueOnly = TRUE)
  wide <- vapply(txt$label, function(s) {
    grid::convertWidth(grid::grobWidth(grid::textGrob(s, gp = txt$gp)), "in",
                       valueOnly = TRUE)
  }, numeric(1))
  grid::upViewport(0)
  list(label = txt$label, right = unname(left + wide))
}

# The width of a figure's legend, in inches.
legend_width <- function(p) {
  f <- tempfile(fileext = ".pdf")
  grDevices::pdf(f, width = 7, height = 7)
  on.exit({grDevices::dev.off(); unlink(f)}, add = TRUE)
  g <- ggplot2::ggplotGrob(p)
  boxes <- g$grobs[grepl("guide-box", g$layout$name, fixed = TRUE)]
  wide <- vapply(boxes, function(b) {
    if (inherits(b, "zeroGrob")) return(0)
    grid::convertWidth(sum(b$widths), "in", valueOnly = TRUE)
  }, numeric(1))
  max(wide)
}

ten_topics <- c("lithium-ion", "sodium-ion", "solid-state electrolytes",
                "silicon anodes", "lithium-sulfur", "redox flow",
                "supercapacitors", "thermoelectrics", "photocatalysis",
                "fuel cells")

frame_of_topics <- function(topics) {
  frame_of(stats::setNames(lapply(seq_along(topics), function(i) (0:3 + 5) * i), topics),
           2017:2020, rep(1000, 4))
}

test_that("a label wraps at its spaces and keeps its count in one piece", {
  long <- "\"virtual reality\" OR \"augmented reality\" (n = 1,462)"
  expect_identical(scopus_wrap_label(long, 80), long)
  expect_identical(scopus_wrap_label(long, 42),
                   "\"virtual reality\" OR \"augmented reality\"\n(n = 1,462)")
  # A word wider than a whole line is cut to fit.
  expect_identical(scopus_wrap_label("abcdefghijk l (n = 5)", 8),
                   "abcdefgh\nijk\nl\n(n = 5)")
})

test_that("a direct label too wide for the margin is wrapped, never cut", {
  skip_if_not_installed("ggplot2")
  skip_if_not_installed("grid")
  long <- "\"virtual reality\" OR \"augmented reality\""
  cmp <- frame_of_topics(c("gamification", long))
  for (p in list(plot_scopus_comparison(cmp),
                 plot_scopus_comparison(cmp, highlight = long))) {
    m <- rendered_label_ends(p, 4.5, 7)
    expect_true(any(grepl("\n", m$label, fixed = TRUE)))
    expect_true(all(m$right <= 7))
  }
  # A label that fits stays on one line.
  m <- rendered_label_ends(plot_scopus_comparison(frame_of_topics(ten_topics[1:8])), 4.5, 7)
  expect_false(any(grepl("\n", m$label, fixed = TRUE)))
  # Two wrapped labels keep a whole label's height between them.
  p <- plot_scopus_comparison(frame_of_topics(paste(ten_topics[1:5], "in energy storage and conversion")))
  m <- rendered_label_gaps(p, 4.6)
  expect_gte(min(diff(m$y)), 2 * m$line)
})

test_that("a legend of many topics fits the page", {
  skip_if_not_installed("ggplot2")
  expect_lte(legend_width(plot_scopus_comparison(frame_of_topics(ten_topics))), 5)
  long <- paste(ten_topics, "in energy storage and conversion")
  expect_lte(legend_width(plot_scopus_comparison(frame_of_topics(long))), 5)
  # Eight names that would take two lines each are listed in the legend too.
  p <- plot_scopus_comparison(frame_of_topics(long[1:8]))
  expect_length(layer_of(p, "GeomEndLabels"), 0L)
  expect_lte(legend_width(p), 5)
  # A name longer than a whole row is wrapped in the legend.
  longer <- paste(long, "and in the recovery of heat from industrial processes")
  expect_lte(legend_width(plot_scopus_comparison(frame_of_topics(longer))), 5)
  expect_lte(
    legend_width(plot_scopus_comparison(frame_of_topics(longer), legend_inside = TRUE)),
    5
  )
})

test_that("the caption stays on the page beside a wide margin of labels", {
  skip_if_not_installed("ggplot2")
  skip_if_not_installed("grid")
  p <- plot_scopus_comparison(frame_of_topics(paste(ten_topics[1:4], "in energy storage")))
  f <- tempfile(fileext = ".pdf")
  grDevices::pdf(f, width = 7, height = 7)
  on.exit({grDevices::dev.off(); unlink(f)}, add = TRUE)
  print(p); grid::grid.force()
  txt <- grid::grid.get("plot.caption", grep = TRUE, global = TRUE)$children[[1L]]
  nms <- grid::grid.ls(viewports = TRUE, grobs = FALSE, print = FALSE)$name
  grid::seekViewport(grep("^caption", nms, value = TRUE)[1])
  right <- grid::current.transform()[3, 1] + grid::convertX(txt$x, "in", valueOnly = TRUE)
  left <- right - grid::convertWidth(grid::grobWidth(txt), "in", valueOnly = TRUE)
  grid::upViewport(0)
  expect_gte(left, 0)
  expect_lte(right, 7)
})

test_that("a long reference and long row names are wrapped", {
  skip_if_not_installed("ggplot2")
  long <- paste("\"virtual reality\" OR \"augmented reality\" OR \"mixed reality\"",
                "OR \"extended reality\"")
  cmp <- rbind(
    scopus_comparison_block("q", "reference", long, 2018:2020, rep(100, 3), rep(100, 3)),
    scopus_comparison_block("q", "comparison", "a", 2018:2020, 1:3, rep(100, 3))
  )
  class(cmp) <- c("scopus_comparison", class(cmp))
  subtitle <- plot_scopus_comparison(cmp)$labels$subtitle
  expect_true(all(nchar(strsplit(subtitle, "\n", fixed = TRUE)[[1L]]) <= 75))
  expect_identical(gsub("\n", " ", subtitle, fixed = TRUE),
                   sprintf("Each line: %% of '%s' records that also match the topic", long))

  rows_of <- function(p) {
    y <- ggplot2::ggplot_build(p)$layout$panel_params[[1]]$y
    y$get_labels()
  }
  top <- structure(
    tibble::new_tibble(list(value = c(long, "Carbon"), n = 2:1), nrow = 2L,
                       class = "scopus_top"),
    by = "source"
  )
  sets <- tibble::tibble(label = c("Carbon", long), query = "q", n = c(20, 500),
                         type = "concept", size = 1L, members = "a")
  class(sets) <- c("scopus_intersections", class(sets))
  for (p in list(plot_scopus_top(top), plot_scopus_intersections(sets))) {
    rows <- rows_of(p)
    expect_identical(gsub("\n", " ", rows, fixed = TRUE), c("Carbon", long))
    expect_true(all(nchar(unlist(strsplit(rows, "\n", fixed = TRUE))) <= 45))
  }
})
