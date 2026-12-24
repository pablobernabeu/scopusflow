# Shared plumbing for the package's print methods ---------------------------
#
# cli emits its output as a condition that the default handler writes to the
# message stream, while an object printed with `print()` goes to standard
# output. knitr collects the two streams separately, so a print method that
# wrote its header with `cli::cli_text()` and then printed a tibble produced two
# output blocks on the documentation site for a single printed object.
#
# `scopus_print_line()` formats the cli string first and writes the result to
# standard output, so every print method emits one stream and knitr renders one
# block. Formatting through cli, and never `sprintf()`, keeps cli's inline
# styling, pluralisation and wrapping at the console width.

scopus_print_line <- function(..., .envir = parent.frame()) {
  # A query or a title can hold what cli cannot print in colour (see
  # scopus_echo_colours()), so a line it stops on is printed without.
  line <- tryCatch(
    cli::cli_fmt(cli::cli_text(..., .envir = .envir)),
    error = function(e) {
      rlang::with_options(
        cli::cli_fmt(cli::cli_text(..., .envir = .envir)),
        cli.num_colors = 1L
      )
    }
  )
  cat(line, sep = "\n")
  invisible(NULL)
}

# The number of colours a line that echoes `text` can be shown in, for the
# `cli.num_colors` option. cli stops with an internal error on a coloured line
# in which a zero-width character stands as a word of its own, as it can in a
# query pasted from a web page, so such a line goes without colour.
scopus_echo_colours <- function(text) {
  words <- unlist(strsplit(text, "[ \n]+"))
  if (any(cli::ansi_nchar(words[nzchar(words)], "width") == 0L)) {
    1L
  } else {
    cli::num_ansi_colors()
  }
}

# Run `expr`, which shows a message of cli's that echoes `text`, in the colours
# that text allows.
scopus_echo <- function(text, expr) {
  rlang::with_options(expr, cli.num_colors = scopus_echo_colours(text))
}
