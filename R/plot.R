#' Plot a topic comparison
#'
#' Draws a line chart of each comparison topic's share of the reference
#' literature over time, from the output of [scopus_compare_topics()]. The chart
#' uses integer year breaks, a colour-blind-safe palette and, for a few topics,
#' labels the lines directly, so that no legend is needed. Shaded bands show
#' how stable each yearly share is.
#'
#' @param x A `scopus_comparison` object from [scopus_compare_topics()].
#' @param pub_count_in_legend Logical. When `TRUE` (the default), each topic's
#'   label carries its total record count, for example `effect size (n = 1,204)`.
#' @param highlight Optional character scalar naming one comparison topic to
#'   emphasise. The named topic is drawn in an accent colour, and the others in
#'   grey, which is useful when one topic is the focus of a figure.
#' @param interval Logical. When `TRUE` (the default), a shaded band around each
#'   line shows a Wilson interval on the yearly share. See *Details* for how to
#'   read it.
#' @param legend_inside Logical. When `TRUE`, and a legend is drawn (that is,
#'   when `highlight` is not set), the legend is placed inside the plotting
#'   panel, in whichever corner has the most free space, on a small
#'   semi-transparent background, where the default places it above the
#'   panel. The lines then carry no direct labels, so that the legend in the
#'   panel identifies the topics. Defaults to `FALSE`, which keeps the legend
#'   above the panel, or the direct line labels a few topics would otherwise
#'   receive.
#' @param ... Currently unused, present for S3 consistency.
#' @return A [ggplot2::ggplot] object. Printing it draws the plot.
#' @details
#' This needs the suggested package \pkg{ggplot2} and raises an error that
#' says so when it is absent. The chart shows the comparison topics alone, since
#' the reference is the 100% denominator against which they are measured. A year
#' for which the reference has no records carries no defined share and is
#' omitted, as is a year for which either count is missing. The caption notes
#' each case.
#'
#' Up to eight topics are labelled directly, and a label too wide for the margin
#' is wrapped. More topics, or several long names, are listed in a legend, whose
#' columns are set to fit a figure at least 5 inches wide. Its rows take height
#' from the panel, so a comparison of many topics needs a taller figure.
#'
#' The shaded band is a Wilson score interval computed from the comparison count
#' and the reference count for each year. 'Scopus' returns exact counts rather
#' than a sample, so the band is not a confidence interval in the inferential
#' sense. It is best read as an illustrative stability range: it is wide where the
#' reference set for a year is small, and so the share would move easily, and
#' narrow where the reference set is large. It says nothing about query wording,
#' indexing lag or coverage, which are the larger real uncertainties.
#' @seealso [scopus_compare_topics()]
#' @examplesIf rlang::is_installed("ggplot2")
#' cmp <- tibble::tibble(
#'   query = "q", query_type = "comparison",
#'   abridged_query = rep(c("computer vision", "drug discovery"), each = 4),
#'   year = rep(2017:2020, 2), n = c(220, 280, 360, 430, 30, 55, 90, 150),
#'   reference_n = rep(1500, 8),
#'   comparison_percentage = c(14.7, 18.7, 24, 28.7, 2, 3.7, 6, 10),
#'   average_comparison_percentage = rep(c(21.5, 5.4), each = 4)
#' )
#' class(cmp) <- c("scopus_comparison", class(cmp))
#' plot_scopus_comparison(cmp)
#' plot_scopus_comparison(cmp, highlight = "drug discovery")
#' plot_scopus_comparison(cmp, legend_inside = TRUE)
#' @export
plot_scopus_comparison <- function(x, pub_count_in_legend = TRUE,
                                   highlight = NULL, interval = TRUE,
                                   legend_inside = FALSE, ...) {
  legend_inside <- isTRUE(legend_inside)
  if (!inherits(x, "scopus_comparison")) {
    scopus_abort_bad_input(
      "`x` must be a `scopus_comparison` object from scopus_compare_topics()."
    )
  }
  rlang::check_installed("ggplot2", reason = "to plot a topic comparison")

  df <- x[x$query_type == "comparison", , drop = FALSE]
  if (nrow(df) == 0L) {
    scopus_abort_bad_input(
      "The comparison contains no comparison topics to plot."
    )
  }

  ref_lab <- unique(x$abridged_query[x$query_type == "reference"])

  # A year whose reference has no records has no share to draw, whatever the
  # topic's own count. Any other share is missing for want of a count.
  no_share <- is.na(df$comparison_percentage)
  ref_n <- if ("reference_n" %in% names(df)) df$reference_n else rep(0, nrow(df))
  n_uncounted <- sum(no_share & (is.na(df$n) | is.na(ref_n)) & !ref_n %in% 0)
  n_no_ref <- sum(no_share) - n_uncounted
  df <- df[!is.na(df$comparison_percentage), , drop = FALSE]
  if (nrow(df) == 0L) {
    scopus_abort_bad_input(
      "The comparison has no finite percentages to plot."
    )
  }
  # In byte order, as scopus_compare_topics() breaks ties, so that the colours
  # and the legend do not depend on the locale.
  topic <- enc2utf8(df$abridged_query)
  df <- df[order(topic, df$year, method = "radix"), , drop = FALSE]

  topics <- unique(df$abridged_query)
  if (!is.null(highlight)) {
    if (!is.character(highlight) || length(highlight) != 1L ||
        !highlight %in% topics) {
      scopus_abort_bad_input(
        sprintf("`highlight` must be one of the comparison topics: %s.",
                paste(topics, collapse = ", "))
      )
    }
  }

  totals <- tapply(df$n, df$abridged_query, sum, na.rm = TRUE)
  # Each count written on its own, as the Python twin writes it: format() over
  # the whole column padded every count to the widest.
  df$label <- if (isTRUE(pub_count_in_legend)) {
    sprintf("%s (n = %s)", df$abridged_query,
            scopus_report_count(totals[df$abridged_query]))
  } else {
    df$abridged_query
  }
  ord <- order(-df$average_comparison_percentage, enc2utf8(df$abridged_query),
               method = "radix")
  df$label <- factor(df$label, levels = unique(df$label[ord]))

  # Wilson interval on the yearly share, when the counts are available.
  show_band <- isTRUE(interval) &&
    all(c("n", "reference_n") %in% names(df)) &&
    any(!is.na(df$reference_n) & df$reference_n > 0 & !is.na(df$n))
  if (show_band) {
    wb <- scopus_wilson(df$n, df$reference_n)
    df$ci_lower <- wb$lower
    df$ci_upper <- wb$upper
  }

  yrs <- sort(unique(df$year))
  one_year <- length(yrs) == 1L
  # Each topic's own last point, since a topic can end before the others do. The
  # rows are in year order within each topic.
  ends <- df[!duplicated(df$abridged_query, fromLast = TRUE), , drop = FALSE]
  accent <- "#BB5566"
  grey <- "grey75"

  # A data-driven upper limit, rounded up to the next 5%, removes dead headroom.
  ymax_src <- if (show_band) df$ci_upper else df$comparison_percentage
  ymax_pad <- min(100, ceiling(max(ymax_src, na.rm = TRUE) / 5) * 5)

  # Label the lines directly when a legend is not needed; otherwise the legend
  # (set up at the foot of this function) is used instead. The labels are spread
  # to the real text height at draw time (see sf_geom_end_labels), but more than
  # would fit in a conservatively short panel would still collide, so beyond that
  # count the legend is the backstop. A label too wide for the margin takes a
  # second line, at about 40 characters. One labelled line is about 0.16 inch
  # (8.8 pt text with leading); the floor tracks the app's short card.
  line_in <- 3.1 * (72.27 / 25.4) / 72.27 * 1.3
  n_lines <- sum(lengths(strwrap(levels(df$label), 40, simplify = FALSE)))
  direct <- length(topics) <= 8L && n_lines <= as.integer(2.2 / line_in)
  # An in-panel legend replaces the direct labels: it becomes the topic key, so
  # the right-margin labels are switched off and the legend (positioned at the
  # foot of this function) carries the mapping instead.
  if (legend_inside && is.null(highlight)) direct <- FALSE

  # The labels start just beyond the points. A single year has no span to scale
  # the gap by, so it takes the width of one year.
  nudge <- if (one_year) 0.02 else diff(range(yrs)) * 0.012 + 0.05

  # Direct labels sit in the right margin (via clip = "off"), which spares the
  # panel the wide in-panel gutter they would otherwise need, so the panel
  # itself stays free of empty space. A label wider than the margin is wrapped.
  labelled <- direct || !is.null(highlight)
  label_room <- if (labelled) {
    min(165, 8 + 4.4 * max(nchar(as.character(ends$label), type = "width")))
  } else {
    5.5
  }

  p <- ggplot2::ggplot(
    df,
    ggplot2::aes(x = .data$year, y = .data$comparison_percentage,
                 group = .data$label)
  )

  # A single year has no line, and a ribbon over it has no width, so its band is
  # drawn as a bar behind the point.
  if (is.null(highlight)) {
    if (show_band && one_year) {
      p <- p + ggplot2::geom_linerange(
        ggplot2::aes(ymin = .data$ci_lower, ymax = .data$ci_upper,
                     colour = .data$label),
        alpha = 0.18, linewidth = 4, show.legend = FALSE
      )
    } else if (show_band) {
      p <- p +
        ggplot2::geom_ribbon(
          ggplot2::aes(ymin = .data$ci_lower, ymax = .data$ci_upper,
                       fill = .data$label),
          alpha = 0.18, colour = NA, show.legend = FALSE
        ) +
        ggplot2::scale_fill_viridis_d(option = "viridis", begin = 0.05,
                                      end = 0.85, guide = "none")
    }
    if (!one_year) {
      p <- p +
        ggplot2::geom_line(ggplot2::aes(colour = .data$label), linewidth = 1)
    }
    p <- p +
      ggplot2::geom_point(ggplot2::aes(colour = .data$label), size = 1.8,
                          stroke = 0) +
      ggplot2::scale_colour_viridis_d(option = "viridis", begin = 0.05,
                                      end = 0.85,
                                      name = if (legend_inside) "Topic" else NULL,
                                      labels = sf_legend_labels)
    if (direct) {
      # Spread the right-edge labels vertically so converging lines do not produce
      # overlapping labels. The spreading runs at draw time against the real text
      # height (sf_geom_end_labels), so it holds at any figure size tall enough
      # to stack the labels. The labels carry no leader lines: colour (the same
      # viridis scale as the lines) and order link each label to its line.
      p <- p + sf_geom_end_labels(
        ggplot2::aes(x = .data$year, y = .data$comparison_percentage,
                     label = .data$label, colour = .data$label),
        data = ends, nudge = nudge, ymax = ymax_pad, room = label_room
      )
    }
  } else {
    df$is_hi <- df$abridged_query == highlight
    ends$is_hi <- ends$abridged_query == highlight
    if (show_band && one_year) {
      p <- p + ggplot2::geom_linerange(
        data = df[df$is_hi, , drop = FALSE],
        ggplot2::aes(ymin = .data$ci_lower, ymax = .data$ci_upper),
        colour = accent, alpha = 0.16, linewidth = 4
      )
    } else if (show_band) {
      p <- p + ggplot2::geom_ribbon(
        data = df[df$is_hi, , drop = FALSE],
        ggplot2::aes(ymin = .data$ci_lower, ymax = .data$ci_upper),
        fill = accent, alpha = 0.16, colour = NA
      )
    }
    p <- p + if (one_year) {
      ggplot2::geom_point(data = df[!df$is_hi, , drop = FALSE], colour = grey,
                          size = 1.8, stroke = 0)
    } else {
      list(
        ggplot2::geom_line(data = df[!df$is_hi, , drop = FALSE], colour = grey,
                           linewidth = 0.7),
        ggplot2::geom_line(data = df[df$is_hi, , drop = FALSE], colour = accent,
                           linewidth = 1.3)
      )
    }
    p <- p +
      ggplot2::geom_point(data = df[df$is_hi, , drop = FALSE], colour = accent,
                          size = 2.2, stroke = 0) +
      sf_geom_end_labels(
        ggplot2::aes(x = .data$year, y = .data$comparison_percentage,
                     label = .data$label),
        data = ends[ends$is_hi, , drop = FALSE], colour = accent,
        nudge = nudge, ymax = ymax_pad, room = label_room
      )
  }

  caption <- sprintf("Source: 'Scopus' Search API. Years %d to %d.",
                     min(yrs), max(yrs))
  if (show_band) {
    caption <- paste0(caption, "\nShaded band: illustrative Wilson stability range (not a confidence interval),\nwider where the reference set is small.")
  }
  if (n_no_ref > 0L) {
    caption <- paste0(
      caption, sprintf("\n%d year-topic value%s omitted for want of reference records.",
                       n_no_ref, if (n_no_ref == 1L) "" else "s")
    )
  }
  if (n_uncounted > 0L) {
    caption <- paste0(
      caption, sprintf("\n%d year-topic value%s omitted because a count is missing.",
                       n_uncounted, if (n_uncounted == 1L) "" else "s")
    )
  }

  # A legend is drawn only when the lines are neither directly labelled nor
  # reduced to a highlighted pair. When one is drawn and `legend_inside` is set,
  # it sits inside the panel in the emptiest corner; otherwise it sits above.
  has_legend <- !direct && is.null(highlight)
  inside <- has_legend && legend_inside

  p <- p +
    ggplot2::scale_x_continuous(
      breaks = scopus_year_breaks(yrs), minor_breaks = NULL,
      limits = if (one_year) yrs + c(-0.5, 0.5) else NULL,
      expand = ggplot2::expansion(mult = c(0.01, if (labelled) 0.03 else 0.02))
    ) +
    ggplot2::scale_y_continuous(
      labels = function(v) paste0(format(v, trim = TRUE), "%"),
      limits = c(0, ymax_pad),
      expand = ggplot2::expansion(mult = c(0, 0.02))
    ) +
    ggplot2::coord_cartesian(clip = "off") +
    ggplot2::labs(
      x = NULL, y = "Share of reference records",
      title = "Topic share within a reference literature, over time",
      subtitle = if (length(ref_lab) == 1L) {
        # Wrapped, since a reference can be a long query.
        scopus_wrap_label(
          sprintf("Each line: %% of '%s' records that also match the topic", ref_lab), 75
        )
      } else {
        NULL
      },
      caption = caption
    ) +
    ggplot2::theme_minimal(base_size = 12) +
    ggplot2::theme(
      panel.grid.minor = ggplot2::element_blank(),
      panel.grid.major.x = ggplot2::element_blank(),
      plot.title.position = "plot",
      # Right-aligned with the edge of the page, where the labels end, since the
      # panel alone is narrower than the caption in a figure 7 inches wide.
      plot.caption = ggplot2::element_text(
        colour = "grey45", size = 8,
        margin = ggplot2::margin(t = 6, r = 5.5 - label_room)
      ),
      plot.margin = ggplot2::margin(5.5, label_room, 5.5, 5.5),
      legend.position = if (!has_legend) "none" else if (inside) "inside" else "top"
    )

  if (has_legend && (!inside || length(topics) > 8L)) {
    p <- p + sf_long_legend(levels(df$label), inside)
  }
  if (inside) {
    corner <- sf_free_corner(df$year, df$comparison_percentage,
                             xlim = range(yrs), ylim = c(0, ymax_pad))
    p <- p + sf_inside_legend_theme(corner)
  }
  p
}

# Pick the panel corner with the most free space for an in-panel legend. The data
# are normalised to the panel's [0, 1] extent, and each corner is scored by its
# distance to the nearest plotted point; the farthest (emptiest) corner wins. The
# return value is the corner in npc coordinates, `c(x, y)` with each 0 or 1.
sf_free_corner <- function(x, y, xlim, ylim) {
  dx <- diff(xlim); dy <- diff(ylim)
  xn <- if (dx > 0) (x - xlim[1]) / dx else rep(0.5, length(x))
  yn <- if (dy > 0) (y - ylim[1]) / dy else rep(0.5, length(y))
  ok <- is.finite(xn) & is.finite(yn)
  xn <- xn[ok]; yn <- yn[ok]
  corners <- list(c(0, 1), c(1, 1), c(0, 0), c(1, 0))  # TL, TR, BL, BR
  if (length(xn) == 0L) return(corners[[1]])
  clearance <- vapply(corners, function(cn) {
    min(sqrt((xn - cn[1])^2 + (yn - cn[2])^2))
  }, numeric(1))
  corners[[which.max(clearance)]]
}

# Break a topic label at its spaces into lines no wider than `room`, by the
# measure `width()` gives of a string. The record count, '(n = 1,204)', stays in
# one piece, and a word wider than a whole line is cut to fit.
scopus_wrap_label <- function(label, room,
                              width = function(s) nchar(s, type = "width")) {
  if (width(label) <= room) {
    return(label)
  }
  words <- strsplit(label, " (?!= |[0-9,]+\\)$)", perl = TRUE)[[1L]]
  lines <- character()
  line <- words[1L]
  for (word in words[-1L]) {
    if (width(paste(line, word)) <= room) {
      line <- paste(line, word)
    } else {
      lines <- c(lines, line)
      line <- word
    }
  }
  lines <- c(lines, line)
  cut_word <- function(line) {
    out <- character()
    while (width(line) > room && nchar(line) > 1L) {
      fits <- vapply(seq_len(nchar(line)), function(k) {
        width(substr(line, 1L, k)) <= room
      }, logical(1))
      k <- max(1L, sum(fits))
      out <- c(out, substr(line, 1L, k))
      line <- substring(line, k + 1L)
    }
    c(out, line)
  }
  paste(unlist(lapply(lines, cut_word)), collapse = "\n")
}

# The room a legend may take across the page, in characters of its 8 pt text:
# one entry of `legend_chars` characters and its key fill a figure 5 inches wide.
legend_chars <- 72L

sf_legend_labels <- function(labels) {
  vapply(as.character(labels), scopus_wrap_label, character(1),
         room = legend_chars, USE.NAMES = FALSE)
}

# The names of the rows of a horizontal chart. Long ones are wrapped, so that
# they leave room for the bars.
scopus_row_labels <- function(labels) {
  vapply(as.character(labels), scopus_wrap_label, character(1), room = 45L,
         USE.NAMES = FALSE)
}

# The layout of a legend with many topics or long names, in as many columns as
# fit a figure 5 inches wide. ggplot2 does not wrap a legend to the page, so one
# with too many columns loses its first and last topics at the page's edges. An
# entry takes about 4.2 pt for each character of the longest label, and 28 pt for
# the key and the gaps. The small text and close rows keep the legend from
# crowding out the panel. Inside the panel it takes at most two columns, as in
# the Python plot.
sf_long_legend <- function(labels, inside) {
  longest <- min(legend_chars, max(nchar(labels, type = "width")))
  columns <- max(1L, as.integer((5 * 72 - 11) %/% (28 + 4.2 * longest)))
  if (inside) columns <- min(columns, 2L)
  rows <- ggplot2::theme(
    legend.text = ggplot2::element_text(size = 8),
    legend.key.height = ggplot2::unit(8, "pt")
  )
  if (utils::packageVersion("ggplot2") >= "3.5.0") {
    rows <- rows + ggplot2::theme(legend.key.spacing.y = ggplot2::unit(4, "pt"))
  }
  list(ggplot2::guides(colour = ggplot2::guide_legend(ncol = columns)), rows)
}

# Theme fragment that anchors the legend inside the panel at `corner` (npc, each
# component 0 or 1), on a small semi-transparent background, mirroring depictr's
# in-panel legend. A short inset keeps it clear of the panel edge, and the legend
# is justified to the same corner so it grows inward. The coordinate-based
# placement moved from `legend.position = c(x, y)` to the "inside" position plus
# `legend.position.inside` in ggplot2 3.5.0, so both spellings are supported.
sf_inside_legend_theme <- function(corner) {
  inset <- 0.02
  pos <- c(if (corner[1] == 0) inset else 1 - inset,
           if (corner[2] == 0) inset else 1 - inset)
  bg <- grDevices::adjustcolor("white", alpha.f = 0.7)
  common <- ggplot2::theme(
    legend.justification = corner,
    legend.background = ggplot2::element_rect(fill = bg, colour = NA),
    legend.key = ggplot2::element_rect(fill = NA, colour = NA),
    legend.margin = ggplot2::margin(3, 5, 3, 5),
    legend.title = ggplot2::element_text(size = 9),
    legend.text = ggplot2::element_text(size = 8)
  )
  if (utils::packageVersion("ggplot2") >= "3.5.0") {
    common + ggplot2::theme(legend.position = "inside",
                            legend.position.inside = pos)
  } else {
    common + ggplot2::theme(legend.position = pos)
  }
}

# Wilson score interval on a binomial share, returned as percentages in [0, 100].
# `x` is the comparison count and `n` the reference count per year.
scopus_wilson <- function(x, n, z = 1.96) {
  phat <- x / n
  denom <- 1 + z^2 / n
  centre <- (phat + z^2 / (2 * n)) / denom
  margin <- (z / denom) * sqrt(phat * (1 - phat) / n + z^2 / (4 * n^2))
  list(
    lower = pmin(pmax((centre - margin) * 100, 0), 100),
    upper = pmin(pmax((centre + margin) * 100, 0), 100)
  )
}

# Nudge label positions apart so none sits within `gap` of another, in their
# original order, moving each as little as possible upwards. Keeps the direct
# end-labels legible where lines converge near the final year. `gap` is one
# height for every label, or the height of each, in which case two neighbours
# keep half of each height between them.
scopus_spread_positions <- function(values, gap) {
  gap <- rep_len(gap, length(values))
  ord <- order(values)
  adjusted <- values
  for (k in seq_along(ord)[-1]) {
    i <- ord[k]
    prev <- ord[k - 1L]
    step <- (gap[i] + gap[prev]) / 2
    if (adjusted[i] < adjusted[prev] + step) {
      adjusted[i] <- adjusted[prev] + step
    }
  }
  adjusted
}

# Direct end-of-line labels that spread themselves apart at draw time. The label
# block is handed to grid as a gTree whose `makeContent` method (below) runs when
# the panel's physical size is finally known, so the minimum vertical gap is one
# rendered line of text, never a fixed fraction of the data range. That keeps
# converging labels from overlapping at any figure size with room to stack them,
# the grid analogue of the Python plot's redraw-time de-collision. Built lazily
# because ggplot2 is a soft dependency; this is only reached after the caller
# has confirmed ggplot2 is installed. `nudge` and `ymax` are in data units;
# `room` is the width of the right margin in points, which the labels are
# wrapped to; `fontsize` is the label text size (3.1 mm in geom_text terms)
# expressed in points.
sf_geom_end_labels <- function(mapping = NULL, data = NULL, nudge = 0,
                               ymax = NA_real_, room = 0, ...) {
  fontsize <- 3.1 * (72.27 / 25.4)
  geom <- ggplot2::ggproto(
    "GeomEndLabels", ggplot2::Geom,
    required_aes = c("x", "y", "label"),
    default_aes = ggplot2::aes(colour = "black"),
    draw_key = ggplot2::draw_key_blank,
    draw_panel = function(self, data, panel_params, coord, nudge = 0,
                          ymax = NA_real_, room = 0, fontsize = 8.82) {
      d <- coord$transform(data, panel_params)
      nudged <- data; nudged$x <- nudged$x + nudge   # label x, in the right margin
      capped <- data; capped$y <- ymax               # the y-axis cap, for overflow
      dn <- coord$transform(nudged, panel_params)
      cap <- coord$transform(capped, panel_params)$y[1]
      grid::gTree(
        x0 = d$x, y0 = d$y, xlab = dn$x, ycap = cap, room = room,
        label = as.character(data$label), col = d$colour,
        lwd = 0.4 * (72.27 / 25.4), fontsize = fontsize,
        cl = "sf_endlabels"
      )
    }
  )
  ggplot2::layer(
    geom = geom, mapping = mapping, data = data, stat = "identity",
    position = "identity", show.legend = FALSE, inherit.aes = FALSE,
    params = list(nudge = nudge, ymax = ymax, room = room, fontsize = fontsize,
                  ...)
  )
}

#' Spread converging end-labels at draw time
#'
#' Internal grid method for the [plot_scopus_comparison()] direct labels. It runs
#' whenever the label grob is drawn, when the panel viewport (and so the rendered
#' text size) is finally known. A label wider than the room between its line's
#' end and the edge of the plot is wrapped, and the labels are spread by at least
#' their own heights, so converging topics do not overlap in any panel tall
#' enough to stack them all. In a shorter panel, the lowest labels are held at
#' its floor and can overlap. The panel coordinates are `[0, 1]` (npc), so the
#' measured text height, the spread and the overflow shift are all in those
#' units. Not called directly.
#' @param x The `sf_endlabels` gTree built by `sf_geom_end_labels()`.
#' @return The gTree with its text children set.
#' @keywords internal
#' @exportS3Method grid::makeContent
makeContent.sf_endlabels <- function(x) {
  gp <- grid::gpar(fontsize = x$fontsize, lineheight = 0.9)
  height <- function(s) {
    grid::convertHeight(grid::grobHeight(grid::textGrob(s, gp = gp)), "npc",
                        valueOnly = TRUE)
  }
  width <- function(s) {
    grid::convertWidth(grid::grobWidth(grid::textGrob(s, gp = gp)), "pt",
                       valueOnly = TRUE)
  }
  # From where each label starts to the edge of the plot, less a hair's breadth.
  # A floor keeps a sliver of a figure from breaking the labels letter by letter.
  beyond <- grid::convertWidth(grid::unit(1 - x$xlab, "npc"), "pt", valueOnly = TRUE)
  room <- pmax(beyond + x$room - 1, 5 * x$fontsize)
  label <- vapply(seq_along(x$label), function(i) {
    scopus_wrap_label(x$label[i], room[i], width)
  }, character(1))
  line <- height("Ag")
  # What the lines after the first add to each label's height.
  extra <- (lengths(strsplit(label, "\n", fixed = TRUE)) - 1L) *
    (height("Ag\nAg") - line)
  # A little leading, so text never touches, and more round a wrapped label, so
  # its lines stand closer to each other than to the next label.
  gap <- line * 1.3 + extra + (extra > 0) * line * 0.5
  label_y <- scopus_spread_positions(x$y0, gap)
  over <- max(label_y + extra / 2) - x$ycap
  if (over > 0) label_y <- label_y - over
  # Graceful floor if the panel is too short to fit them all.
  label_y <- pmax(label_y, extra / 2)
  # No leader lines: where labels converge they must be nudged apart, and a
  # leader from each line's end to its nudged label then cuts across the
  # neighbouring labels' text. The labels are colour-matched to their lines and
  # spread in the same order as the line ends, so the link stays clear without
  # one.
  txt <- grid::textGrob(
    label, grid::unit(x$xlab, "npc"), grid::unit(label_y, "npc"),
    hjust = 0, gp = grid::gpar(col = x$col, fontsize = x$fontsize, lineheight = 0.9),
    name = "sf_endlabels_text"
  )
  grid::setChildren(x, grid::gList(txt))
}

#' @rdname plot_scopus_comparison
#' @param object A `scopus_comparison` object (for the `autoplot()` method).
#' @exportS3Method ggplot2::autoplot
autoplot.scopus_comparison <- function(object, ...) {
  plot_scopus_comparison(object, ...)
}
