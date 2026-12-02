# Helpers for keeping data-raw/afl_tables_playerstats/player_mapping_afltables.csv
# up to date. fitzRoy joins scraped afltables match data to this table by the
# player-page URL to get each player's ID, so any player whose URL isn't in it
# with an ID comes back from fitzRoy::fetch_player_stats_afltables() with
# ID = NA (fitzRoy issue #286).

#' Which players still need an ID looked up from their afltables page?
#'
#' A player needs a lookup unless their URL is already in the mapping *with an
#' ID*. That covers three cases:
#'
#' * debutants who aren't in the mapping yet;
#' * players whose afltables page has been renamed (afltables gives a
#'   numbered suffix to everyone sharing a name, e.g. `Charlie_Cameron.html`
#'   became `Charlie_Cameron3.html` during 2025), so their new URL isn't in it;
#' * players already in the mapping whose earlier lookup failed and left
#'   ID = NA. These used to be skipped forever, because the old check only
#'   looked for URLs missing from the mapping, and skipped the whole update
#'   whenever the row counts matched.
#'
#' @param candidates One row per player from afltables' debut list, with
#'   `rank` and `url` columns.
#' @param mapping The current mapping table, with `url` and `ID` columns.
#' @return The rows of `candidates` to look up, with `ID` reset to NA.
players_needing_ids <- function(candidates, mapping) {
  known <- dplyr::filter(mapping, !is.na(.data$ID))

  candidates %>%
    dplyr::anti_join(known, by = "url") %>%
    dplyr::mutate(ID = NA_integer_)
}
