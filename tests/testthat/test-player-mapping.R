# fitzRoy issue #286: players missing from player_mapping_afltables.csv come
# back from fetch_player_stats_afltables() with ID = NA. The weekly script must
# look up every player whose URL isn't in the mapping *with an ID*.

source(here::here("scripts", "helpers", "player_mapping.R"))

mapping <- tibble::tibble(
  rank = c(1, 2, 3, 4),
  player = c("Known Player", "Charlie Cameron", "Billy Wilson", "Archie Roberts"),
  url = c(
    "https://afltables.com/afl/stats/players/K/Known_Player.html",
    "https://afltables.com/afl/stats/players/C/Charlie_Cameron.html",
    "https://afltables.com/afl/stats/players/B/Billy_Wilson2.html",
    "https://afltables.com/afl/stats/players/A/Archie_Roberts1.html"
  ),
  ID = c(10, 12277, NA, 13168)
)

candidates <- tibble::tibble(
  rank = c(1, 2, 3, 4, 5),
  player = c("Known Player", "Charlie Cameron", "Billy Wilson", "Archie Roberts", "Sam Grlj"),
  url = c(
    "https://afltables.com/afl/stats/players/K/Known_Player.html",
    # afltables renamed this page during 2025
    "https://afltables.com/afl/stats/players/C/Charlie_Cameron3.html",
    "https://afltables.com/afl/stats/players/B/Billy_Wilson2.html",
    "https://afltables.com/afl/stats/players/A/Archie_Roberts1.html",
    # debutant since the mapping was last updated
    "https://afltables.com/afl/stats/players/S/Sam_Grlj.html"
  ),
  ID = NA_integer_
)

test_that("debutants, renamed pages and failed lookups all get looked up", {
  out <- players_needing_ids(candidates, mapping)

  expect_setequal(out$player, c("Sam Grlj", "Charlie Cameron", "Billy Wilson"))
  expect_true(all(is.na(out$ID)))
})

test_that("players already mapped with an ID aren't fetched again", {
  out <- players_needing_ids(candidates, mapping)
  expect_false(any(c("Known Player", "Archie Roberts") %in% out$player))
})

test_that("nothing is looked up when every player is mapped with an ID", {
  full <- dplyr::mutate(candidates, ID = seq_along(rank))
  expect_equal(nrow(players_needing_ids(candidates, full)), 0)
})

test_that("the committed mapping uses the URLs 2025+ match pages link to", {
  m <- readr::read_csv(
    data_path("afl_tables_playerstats", "player_mapping_afltables.csv"),
    show_col_types = FALSE
  )
  renamed <- c(
    "https://afltables.com/afl/stats/players/C/Charlie_Cameron3.html" = 12277,
    "https://afltables.com/afl/stats/players/J/Jack_Graham2.html" = 12576,
    "https://afltables.com/afl/stats/players/J/Jack_Ross3.html" = 12712,
    "https://afltables.com/afl/stats/players/J/Jack_Williams3.html" = 12962
  )
  got <- m$ID[match(names(renamed), m$url)]
  expect_equal(got, unname(renamed))
})
