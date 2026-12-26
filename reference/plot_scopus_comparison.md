# Plot a topic comparison

Draws a line chart of each comparison topic's share of the reference
literature over time, from the output of
[`scopus_compare_topics()`](https://pablobernabeu.github.io/scopusflow/reference/scopus_compare_topics.md).
The chart uses integer year breaks, a colour-blind-safe palette and, for
a few topics, labels the lines directly, so that no legend is needed.
Shaded bands show how stable each yearly share is.

## Usage

``` r
plot_scopus_comparison(
  x,
  pub_count_in_legend = TRUE,
  highlight = NULL,
  interval = TRUE,
  legend_inside = FALSE,
  ...
)

# S3 method for class 'scopus_comparison'
autoplot(object, ...)
```

## Arguments

- x:

  A `scopus_comparison` object from
  [`scopus_compare_topics()`](https://pablobernabeu.github.io/scopusflow/reference/scopus_compare_topics.md).

- pub_count_in_legend:

  Logical. When `TRUE` (the default), each topic's label carries its
  total record count, for example `effect size (n = 1,204)`.

- highlight:

  Optional character scalar naming one comparison topic to emphasise.
  The named topic is drawn in an accent colour, and the others in grey,
  which is useful when one topic is the focus of a figure.

- interval:

  Logical. When `TRUE` (the default), a shaded band around each line
  shows a Wilson interval on the yearly share. See *Details* for how to
  read it.

- legend_inside:

  Logical. When `TRUE`, and a legend is drawn (that is, when `highlight`
  is not set), the legend is placed inside the plotting panel, in
  whichever corner has the most free space, on a small semi-transparent
  background, where the default places it above the panel. The lines
  then carry no direct labels, so that the legend in the panel
  identifies the topics. Defaults to `FALSE`, which keeps the legend
  above the panel, or the direct line labels a few topics would
  otherwise receive.

- ...:

  Currently unused, present for S3 consistency.

- object:

  A `scopus_comparison` object (for the `autoplot()` method).

## Value

A [ggplot2::ggplot](https://ggplot2.tidyverse.org/reference/ggplot.html)
object. Printing it draws the plot.

## Details

This needs the suggested package ggplot2 and raises an error that says
so when it is absent. The chart shows the comparison topics alone, since
the reference is the 100% denominator against which they are measured. A
year for which the reference has no records carries no defined share and
is omitted, as is a year for which either count is missing. The caption
notes each case.

Up to eight topics are labelled directly, and a label too wide for the
margin is wrapped. More topics, or several long names, are listed in a
legend, whose columns are set to fit a figure at least 5 inches wide.
Its rows take height from the panel, so a comparison of many topics
needs a taller figure.

The shaded band is a Wilson score interval computed from the comparison
count and the reference count for each year. 'Scopus' returns exact
counts rather than a sample, so the band is not a confidence interval in
the inferential sense. It is best read as an illustrative stability
range: it is wide where the reference set for a year is small, and so
the share would move easily, and narrow where the reference set is
large. It says nothing about query wording, indexing lag or coverage,
which are the larger real uncertainties.

## See also

[`scopus_compare_topics()`](https://pablobernabeu.github.io/scopusflow/reference/scopus_compare_topics.md)

## Examples

``` r
cmp <- tibble::tibble(
  query = "q", query_type = "comparison",
  abridged_query = rep(c("computer vision", "drug discovery"), each = 4),
  year = rep(2017:2020, 2), n = c(220, 280, 360, 430, 30, 55, 90, 150),
  reference_n = rep(1500, 8),
  comparison_percentage = c(14.7, 18.7, 24, 28.7, 2, 3.7, 6, 10),
  average_comparison_percentage = rep(c(21.5, 5.4), each = 4)
)
class(cmp) <- c("scopus_comparison", class(cmp))
plot_scopus_comparison(cmp)

plot_scopus_comparison(cmp, highlight = "drug discovery")

plot_scopus_comparison(cmp, legend_inside = TRUE)
```
