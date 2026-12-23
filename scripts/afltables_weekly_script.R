# Weekly Script for AFL tables data
# This script runs weekly on a CRON Job on Github. The data is sometimes used in the
# fitzRoy package to cache data rather than having to scrape the websites regularly

# Setup --------------------------------------------
# Libraries
library(here)
library(tidyverse)
library(fitzRoy)
library(cli)
library(arrow)

# A single throttled or blipped request used to abort the whole run - see the
# comments in this helper. Pace the page requests and retry them instead.
source(here::here("scripts", "helpers", "network.R"))
patch_fitzroy_reader()
source(here::here("scripts", "helpers", "player_mapping.R"))

# Variables
end_year <- as.numeric(format(Sys.Date(), "%Y"))
total_seasons <- 1897:end_year
seasons <- (end_year-1):end_year
rescrape_start_season <- min(seasons)
rescrape <- TRUE

# Update IDs ----

# scrapes players and IDs from afltables
library(stringr)
library(readr)
library(dplyr)
library(janitor)
library(fitzRoy)

# Ensure the package data is loaded
player_mapping_afltables <-  readr::read_csv(here::here("data-raw", "afl_tables_playerstats", "player_mapping_afltables.csv"))

# Define the URL
url <- "https://afltables.com/afl/stats/biglists/bg10.txt"

# Read the content from the URL. Retried like the page reads further down: a
# bare read here had no retry, and a single 10 second connection timeout on
# this file ended the 23 Dec 2026 test run before any scraping started.
content <- with_retry(
  function() read_lines(url),
  what = "Reading the afltables player list"
)

# Create a function to split the rows correctly
split_row <- function(row) {
  # Use regex to split the row into components, handling both cases
  parts_with_dob <- str_match(row, "^(\\d+\\.\\s+)([\\w\\s\\-]+)\\s{2,}(\\d{1,2}\\-\\w{3}\\-\\d{4})\\s{2,}([A-Z]{2}|R\\d+)\\s{2,}([\\w\\s]+)\\s{2,}([\\d\\-A-Za-z\\*]+)$")
  parts_without_dob <- str_match(row, "^(\\d+\\.\\s+)([\\w\\s\\-]+)\\s{2,}([A-Z]{2}|R\\d+)\\s{2,}([\\w\\s]+)\\s{2,}([\\d\\-A-Za-z\\*]+)$")
  
  if (!is.na(parts_with_dob[1, 1])) {
    # Row with DOB
    return(data.frame(
      Rank = as.integer(str_trim(parts_with_dob[1, 2])),
      Player = str_trim(parts_with_dob[1, 3]),
      DOB = parts_with_dob[1, 4],
      Round = parts_with_dob[1, 5],
      Match = parts_with_dob[1, 6],
      Date = parts_with_dob[1, 7],
      stringsAsFactors = FALSE
    ))
  } else if (!is.na(parts_without_dob[1, 1])) {
    # Row without DOB
    return(data.frame(
      Rank = as.integer(str_trim(parts_without_dob[1, 2])),
      Player = str_trim(parts_without_dob[1, 3]),
      DOB = NA,
      Round = parts_without_dob[1, 4],
      Match = parts_without_dob[1, 5],
      Date = parts_without_dob[1, 6],
      stringsAsFactors = FALSE
    ))
  }
  return(NULL)
}

# Apply the split_row function to each row
data_list <- purrr::map(content[-(1:2)], split_row) # Skip the first two header rows

# Combine the list into a single data frame
data_clean <- do.call(rbind, data_list)

# Clean the column names
data_clean <- data_clean %>%
  janitor::clean_names()


# This used to be skipped whenever the mapping had as many rows as the debut
# list. That missed players whose lookup had failed (ID = NA) and players whose
# afltables page had been renamed, so their ID stayed NA in every later scrape
# (fitzRoy issue #286). Always work out who needs a lookup instead - it's cheap,
# and only those players' pages are fetched.
{
  # Load necessary libraries
  library(rvest)
  library(dplyr)
  library(stringr)
  
  # Define the function to extract the number from the script tag with error handling
  extract_number_from_url <- function(url) {
    tryCatch(
      {
        # Read the webpage content
        webpage <- read_html(url)
        
        # Extract the content of all script tags
        script_tags <- webpage %>%
          html_nodes("script") %>%
          html_text()
        
        # Filter the script tags to find the one containing 'document.write'
        filtered_script <- script_tags[str_detect(script_tags, "document\\.write\\(r\\[(\\d+)\\]\\);")]
        
        # Use regex to extract the specific number from the filtered script
        number <- as.integer(str_extract(filtered_script, "(?<=document\\.write\\(r\\[)\\d+(?=\\]\\);)"))
        
        # Return the extracted number, or NA if no number is found
        if (length(number) == 0) {
          return(NA_integer_)
        } else {
          return(number)
        }
      },
      error = function(e) {
        # Return NA if there's an error
        return(NA_integer_)
      }
    )
  }
  
  # Create a function to format the player's name for the URL with suffix handling
  format_player_url <- function(player_name, suffix) {
    # Split the player name into parts
    names <- str_split(player_name, "\\s+", simplify = TRUE)
    
    # Combine all parts of the name with underscores
    formatted_name <- paste(names, collapse = "_")
    
    # Create the full URL with or without the suffix
    if (suffix == "") {
      url <- paste0("https://afltables.com/afl/stats/players/", substr(names[1], 1, 1), "/", formatted_name, ".html")
    } else {
      url <- paste0("https://afltables.com/afl/stats/players/", substr(names[1], 1, 1), "/", formatted_name, suffix, ".html")
    }
    
    return(url)
  }
  
  # Generate the URLs with and without suffixes for duplicate names
  player_urls_tibble <- data_clean %>%
    dplyr::group_by(player) %>%
    dplyr::mutate(suffix = case_when(
      n() == 1 ~ "",
      TRUE ~ as.character(row_number() - 1)
    )) %>%
    dplyr::ungroup() %>%
    dplyr::mutate(url = mapply(format_player_url, player, suffix))
  
  # Initialize a new column 'ID' with NA values
  player_urls_tibble <- player_urls_tibble %>%
    dplyr::mutate(
      ID = NA_integer_,
      suffix = suffix %>% as.double()
        )
  
  # manually adjust IDs and urls
  player_urls_tibble <- player_urls_tibble %>%
    mutate(
      url = case_when(
        rank == 2530 ~ "https://afltables.com/afl/stats/players/J/Jack_Paterson.html", #6712
        rank == 3790 ~ "https://afltables.com/afl/stats/players/J/Jack_Patterson.html", #2060
        rank == 7239 ~ "https://afltables.com/afl/stats/players/R/Robert_Miller1.html", #3362
        # Charlie Cameron (12277), Jack Graham (12576), Jack Ross (12712) and
        # Jack Williams (12962) used to be pinned here to their unsuffixed
        # pages. afltables renamed those during 2025 to the numbered form the
        # rule above already produces (Charlie_Cameron3.html etc.), so the
        # pins pointed at URLs match pages no longer link to and every one of
        # their 2025-26 games came back with ID = NA (fitzRoy issue #286).
        TRUE ~ url # retain the original url if the rank is not in the specified set
      )
    )
  
  loop_df <- players_needing_ids(player_urls_tibble, player_mapping_afltables)
  
  # Choose which URLs to loop through
  loop_urls <- which(is.na(loop_df$ID))
  
  # Iterate through each URL in the tibble
  for (i in loop_urls) {
    # Extract the number for the current URL
    loop_df$ID[i] <- extract_number_from_url(loop_df$url[i])
    
    # Print progress
    cat("Processed:", i, "of", length(loop_urls), "\n")
  }
  
  if (nrow(loop_df) == 0) {
    cli::cli_alert_info("No new players")
  }

  still_missing <- loop_df %>% dplyr::filter(is.na(.data$ID))
  if (nrow(still_missing) > 0) {
    # Left as NA and retried next week - but say so, rather than leaving it to
    # surface as an NA ID in fitzRoy.
    cli::cli_alert_warning(
      "Could not find an afltables ID for {nrow(still_missing)} player{?s}: {.url {still_missing$url}}"
    )
  }

  player_mapping_afltables <- rows_upsert(player_mapping_afltables, loop_df, by = "rank")
  
  player_mapping_afltables <- player_mapping_afltables %>%
    dplyr::arrange(rank)
  
  readr::write_csv(player_mapping_afltables, here::here("data-raw", "afl_tables_playerstats", "player_mapping_afltables.csv"))
}


# Player Stats - afltables -----------------------------------------------------

## Fetch data
cli::cli_progress_step("Fetching afltables player stats")

# Retried as a whole as well as per-page: fitzRoy reads its cached ID data
# with a bare readr::read_csv(url(...)) that the per-page retry cannot reach,
# and that read is what a 429 from raw.githubusercontent hit on 2026-08-18.
afldata_old <- with_retry(
  function() fetch_player_stats_afltables(total_seasons),
  what = "Fetching cached afltables player stats"
)

afldata_old <- afldata_old %>% dplyr::filter(!Season %in% seasons)

afldata_new <- with_retry(
  function() {
    fetch_player_stats_afltables(
      seasons,
      rescrape = rescrape,
      rescrape_start_season = rescrape_start_season
    )
  },
  what = "Rescraping afltables player stats"
)

afldata <- dplyr::bind_rows(afldata_old, afldata_new)

## Tidy data
cli::cli_progress_step("Tidying afltables player stats")

# remove duplicate games if exist
afldata <- distinct(afldata)

## Save data
cli::cli_progress_step("Saving afltables player stats")

# Write ids file
id <- afldata %>%
  dplyr::ungroup() %>%
  dplyr::mutate(
    Player = paste(First.name, Surname),
    Team = Playing.for
  ) %>%
  dplyr::select(Season, Player, ID, Team) %>%
  distinct()

write_csv(id, here::here("data-raw", "afl_tables_playerstats", "player_ids.csv"))
save(afldata, file = here::here("data-raw", "afl_tables_playerstats", "afldata.rda"))

dir.create(here::here("data"), showWarnings = FALSE)
arrow::write_parquet(afldata, here::here("data", "afltables_player_stats.parquet"))
