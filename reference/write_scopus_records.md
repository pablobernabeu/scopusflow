# Read and write 'Scopus' record sets

Save a
[scopus_records](https://pablobernabeu.github.io/scopusflow/reference/scopus_records.md)
tibble to disk and read it back, with a stable round-trip. The file
extension selects the format. An `.rds` file preserves the types and
class exactly, while a `.csv` file is portable plain text. The optional
`authkeywords` column a `view = "COMPLETE"` retrieval adds (see
[`scopus_records()`](https://pablobernabeu.github.io/scopusflow/reference/scopus_records.md))
round-trips through both formats, and so do the columns
`fields = "extended"` adds. A `.csv` file reads them back as text, apart
from the integer `open_access`, so an ISSN keeps its leading zeros. The
attributes a live retrieval carries, including `retrieved_at` and
`scopusflow_version` (see
[`scopus_fetch()`](https://pablobernabeu.github.io/scopusflow/reference/scopus_fetch.md)),
survive the `.rds` form only: `.csv` is a table of columns and cannot
hold them, so save as `.rds` when a set is a baseline to be compared
against later.

## Usage

``` r
write_scopus_records(x, path)

read_scopus_records(path)
```

## Arguments

- x:

  A
  [scopus_records](https://pablobernabeu.github.io/scopusflow/reference/scopus_records.md)
  tibble to write.

- path:

  Explicit file path. The functions read from, or write to, exactly this
  path and leave the working directory alone. Parent directories are
  assumed to exist already.

## Value

`write_scopus_records()` returns `x` invisibly. `read_scopus_records()`
returns a
[scopus_records](https://pablobernabeu.github.io/scopusflow/reference/scopus_records.md)
tibble.

## Details

A `.csv` file is written and read as UTF-8 in every locale. One written
by another tool reads back as well, provided that it is encoded as
UTF-8, is separated by commas and spells at least one column as
[`scopus_records()`](https://pablobernabeu.github.io/scopusflow/reference/scopus_records.md)
does. A file in another encoding, as spreadsheet software can save one,
raises a `scopus_error_bad_input` error that asks for it to be saved as
UTF-8. A file with none of those columns raises an error of the same
class that names the columns it has. A record column that the file lacks
is filled with `NA`. A blank field reads as missing, since pandas and
spreadsheet software write a missing value that way, and so does the
text `NA`, which R writes for one. A field that holds the word `NA`
itself therefore reads as missing too.

Any other column, such as a screening decision that you added, is kept
after the record columns. The `.rds` form keeps its type. From a `.csv`
file, it takes the type its values suggest, as
[`utils::type.convert()`](https://rdrr.io/r/utils/type.convert.html)
finds it, so a code such as `007` becomes the number 7, and `0x1A` the
number 26, which the Python package keeps as text. A column with a whole
number of 9007199254740992 (2^53) or more, such as a long identifier,
stays text, because a number in R would lose its last digits. The Python
package reads such a column as whole numbers when no value is missing
and all of them fit in 64 bits, and otherwise keeps it as text too.

## Examples

``` r
# A round trip on the bundled corpus of real articles, which stands in for
# a retrieval of your own because 'Scopus' records may not be redistributed.
# The .rds form restores the object exactly.
rds <- tempfile(fileext = ".rds")
write_scopus_records(example_records, rds)
identical(read_scopus_records(rds), example_records)
#> [1] TRUE

# The .csv form is portable plain text and reads back to the same schema.
csv <- tempfile(fileext = ".csv")
write_scopus_records(example_records, csv)
head(read_scopus_records(csv))
#> <scopus_records> 6 records
#> query: "graphene supercapacitor"
#> # A tibble: 6 × 9
#>   entry_number scopus_id doi     title authors  year date  publication citations
#>          <int> <chr>     <chr>   <chr> <chr>   <int> <chr> <chr>           <int>
#> 1            1 NA        10.155… Enha… Jianhu…  2015 2015… Journal of…         1
#> 2            2 NA        NA      Fabr… Patric…  2015 2015… DigitalCom…         0
#> 3            3 NA        10.102… Flex… Zhiwei…  2015 2015… ACS Applie…       469
#> 4            4 NA        10.101… Heav… Vikran…  2015 2015… Electrochi…       195
#> 5            5 NA        10.100… Grap… Chih-T…  2015 2015… Small             108
#> 6            6 NA        10.101… Nano… Hao Ya…  2015 2015… Journal of…        47
```
