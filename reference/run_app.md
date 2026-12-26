# Launch the scopusflow app

Starts a local, code-free Shiny app for building a search, retrieving
records, comparing topic trends and exporting the results, with a live
terminal that streams the retrieval's progress and a panel that mirrors
every choice as runnable R code. Its 'Demo mode', on by default, draws
records from the bundled
[example_records](https://pablobernabeu.github.io/scopusflow/reference/example_records.md)
corpus and synthesises a topic comparison, so the whole workflow can be
explored with no key and no network. Switch it off and paste a key into
the app's key field to query 'Scopus' for real. The app uses only that
key, held in the session, and does not read `SCOPUS_API_KEY` or the
`scopusflow.api_key` option, while the script it writes finds the key as
[`scopus_has_key()`](https://pablobernabeu.github.io/scopusflow/reference/scopus_has_key.md)
describes. An institutional token, for which the app has no field, is
found as described there. The app runs on your own machine. Your API key
goes only to Elsevier's API, with each request, and the requests come
from your own network, which is what the 'Scopus' API expects. It needs
the suggested packages shiny, bslib and callr, and ggplot2 for the plots
and fansi for coloured terminal output.

## Usage

``` r
run_app(host = "127.0.0.1", port = NULL, launch.browser = TRUE)
```

## Arguments

- host:

  The address to listen on. Defaults to `"127.0.0.1"`, so the app is
  reachable only from your own machine and the key is never exposed on
  the network.

- port:

  The port to listen on, or `NULL` (the default) to choose one.

- launch.browser:

  Logical, whether to open a browser. Passed to
  [`shiny::runApp()`](https://rdrr.io/pkg/shiny/man/runApp.html).

## Value

Called for its side effect of running the app. It does not return until
the app is closed.

## See also

[`scopus_plan()`](https://pablobernabeu.github.io/scopusflow/reference/scopus_plan.md),
[`scopus_fetch_plan()`](https://pablobernabeu.github.io/scopusflow/reference/scopus_fetch_plan.md)

## Examples

``` r
if (FALSE) { # \dontrun{
run_app()
} # }
```
