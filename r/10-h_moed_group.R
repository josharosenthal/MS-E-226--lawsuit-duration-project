# =============================================================================
# 10-h_moed_group.R — what the big E.D. Mo. group behind "rank 161-180" is (Josh, 2 Dec 2026;
# change 124). TRAINING CASES ONLY. Follows 10-g, which found one consolidation group of 1,136
# moed cases, all in defendant_firm_appeared "rank 161-180", carrying 25% of that coefficient's
# group-clustered variance (moed: 86% of the court-clustered variance).
#
# Takes the OLS sample (training, ended in court) in "rank 161-180" in moed, finds its largest
# consolidation group (as 10-a builds cons_group) and describes it: consolidation role, MDL flag,
# nature of suit, cause, jurisdiction, party types and counts, plaintiff firm size, filing dates,
# number of distinct judges (not named), and median duration against the court's other cases.
# Then the most common FIRST-DEFENDANT names in the group (from parties.parquet), so the
# defendant can be identified. These are printed to the terminal only (Josh asked for the
# defendant, 2 Dec 2026); nothing is written to disk.
#   module load r
#   Rscript ~/scales_setup/r/10-h_moed_group.R          (login node is fine: a minute or two)
# =============================================================================

r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))
source(file.path(r_dir, "00_sample.R"))
options(width = 200)
court_code <- Sys.getenv("GROUP_COURT", "moed"); level <- Sys.getenv("GROUP_LEVEL", "rank 161-180")

dbExecute(con, sprintf("CREATE OR REPLACE TEMP TABLE hg AS
  WITH k AS (
    SELECT *,
      regexp_extract(CAST(case_id AS VARCHAR), '([0-9]{2})-[a-z]{2}-', 1) || '-' ||
        ltrim(regexp_extract(CAST(case_id AS VARCHAR), '-[a-z]{2}-([0-9]+)', 1), '0') AS own_key,
      CASE WHEN nullif(trim(CAST(lead_case_id AS VARCHAR)), '') IS NOT NULL
           THEN regexp_extract(CAST(lead_case_id AS VARCHAR), '([0-9]{2})-[a-z]{2}-', 1) || '-' ||
                ltrim(regexp_extract(CAST(lead_case_id AS VARCHAR), '-[a-z]{2}-([0-9]+)', 1), '0') END AS lead_key
    FROM train_fjc WHERE duration_capped_days IS NOT NULL AND event_observed AND court = '%s')
  SELECT *, CASE WHEN lead_key IS NOT NULL AND lead_key <> '-' THEN court || '|' || lead_key
                 WHEN coalesce(consolidation_role = 'lead', false) AND own_key <> '-' THEN court || '|' || own_key
                 ELSE ucid END AS cons_group
  FROM k", court_code))
g <- dbGetQuery(con, sprintf("SELECT cons_group, count(*) AS n FROM hg WHERE CAST(defendant_firm_appeared AS VARCHAR) = '%s'
                              GROUP BY 1 ORDER BY n DESC LIMIT 5", level))
cat(sprintf("%s, %s, OLS sample: %d cases; largest consolidation groups: %s\n", court_code, level,
            dbGetQuery(con, sprintf("SELECT count(*) FROM hg WHERE CAST(defendant_firm_appeared AS VARCHAR) = '%s'", level))[[1]],
            paste(g$n, collapse = ", ")))
if (!nrow(g)) stop("No cases in that court and level.")
dbWriteTable(con, "hg_top", data.frame(cons_group = g$cons_group[1]), temporary = TRUE, overwrite = TRUE)
dbExecute(con, "CREATE OR REPLACE TEMP TABLE hg1 AS SELECT * FROM hg WHERE cons_group IN (SELECT cons_group FROM hg_top)")
cat(sprintf("\nThe largest group: %d cases (all levels; %d in %s)\n",
            dbGetQuery(con, "SELECT count(*) FROM hg1")[[1]],
            dbGetQuery(con, sprintf("SELECT count(*) FROM hg1 WHERE CAST(defendant_firm_appeared AS VARCHAR) = '%s'", level))[[1]], level))
show <- function(v) { x <- dbGetQuery(con, sprintf("SELECT coalesce(CAST(%s AS VARCHAR), '(missing)') AS value, count(*) AS n FROM hg1 GROUP BY 1 ORDER BY n DESC LIMIT 6", v))
  cat(sprintf("  %-24s %s\n", v, paste(sprintf("%s (%d)", x$value, x$n), collapse = "; "))) }
for (v in c("consolidation_role", "mdl_any", "nature_suit", "cause_group", "jurisdiction", "arrival_route", "class_action_alleged",
            "first_plaintiff_type", "first_defendant_type", "plaintiff_firm_cases", "defendant_firm_appeared", "judge_type", "any_referral"))
  if (v %in% dbListFields(con, "hg1")) show(v)
s <- dbGetQuery(con, "SELECT min(start_date) AS first_filed, max(start_date) AS last_filed, count(DISTINCT judge) AS n_judges,
                        median(duration_capped_days) AS median_days, median(n_plaintiffs) AS median_plaintiffs, median(n_defendants) AS median_defendants FROM hg1")
o <- dbGetQuery(con, "SELECT median(duration_capped_days) AS median_days, count(*) AS n FROM hg WHERE cons_group NOT IN (SELECT cons_group FROM hg_top)")
cat(sprintf("  filed %s to %s; %d distinct judge(s); median duration %s days (the court's other %d ended cases: %s days);\n  median plaintiffs %s, defendants %s per case\n",
            s$first_filed, s$last_filed, s$n_judges, s$median_days, o$n, o$median_days, s$median_plaintiffs, s$median_defendants))

# The defendant: the first-listed defendant in each case of the group (terminal only)
dn <- dbGetQuery(con, sprintf("
  WITH p AS (SELECT p.ucid, p.party_index, CAST(p.name AS VARCHAR) AS name,
               CASE WHEN regexp_matches(lower(trim(coalesce(CAST(p.role AS VARCHAR), ''))), '^(defendant|respondent)')
                      OR lower(coalesce(CAST(p.party_type AS VARCHAR), '')) LIKE 'defendant%%' THEN 'D' END AS side
             FROM '%s/parties.parquet' p WHERE p.ucid IN (SELECT ucid FROM hg1)),
  f AS (SELECT DISTINCT ON (ucid) ucid, name FROM p WHERE side = 'D' ORDER BY ucid, party_index)
  SELECT name AS first_defendant, count(*) AS n_cases FROM f GROUP BY 1 ORDER BY 2 DESC LIMIT 5", pq))
cat("\nMost common first-listed defendants in the group (terminal only, not saved):\n"); print(dn, row.names = FALSE)
