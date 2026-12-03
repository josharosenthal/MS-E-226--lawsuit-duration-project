# =============================================================================
# 02-c_data_checks_referrals.R — who are the referred judges, and what are the referrals FOR?
# (Josh, 29 Nov 2026; changes 117 and 119). TRAINING CASES ONLY; the holdout is not read.
#
# Why: any_referral is TRUE when SCALES's referred_judges list is non-empty - the "Referred to:"
# line of the PACER docket header when the docket was collected (PACER-tools parse_pacer.py).
# It has no date and no purpose. This checks, on a random sample:
#   (1) the referred judges: magistrate, district (Article III) judge, bankruptcy, unidentified
#   (2) the docket language of the referral, and what it is for (settlement, discovery,
#       a dispositive motion, all pretrial matters, the whole case by consent, ...), and when.
#
# Sample: 10,000 cases (n_sample) drawn at random (fixed order: hash of the case ID) from the
# training cases that ended in court with any_referral TRUE - the OLS sample of 10-a (run 4).
#
# (1) Each referred name, in this order:
#   magistrate      "Magistrate" (or M.J. / USMJ) in the name
#   bankruptcy      "Bankruptcy" in the name
#   district judge  "District Judge" in the name, or the surname (last 1-3 words) is an Article III
#                   judge of this court in the FJC directory (reference/fjc_district_judges.csv)
#   unidentified    none of these (most are probably magistrates listed without a title; the
#                   magistrate list in 01_build_features is NOT used - it is learned from these
#                   same referral lists, so using it here would be circular)
#   Also: whether the referred judge is the assigned judge (same surname).
#
# (2) Docket entries, searched in two tiers:
#   Tier 1 (narrow): "refer..." within 100 characters of judge / magistrate / MJ (either order),
#           28 U.S.C. 636(b), "order of reference", "reference to the magistrate / judge"
#   Tier 2 (wider), ONLY for cases with no tier-1 entry: "refer..." alone, "designated ... judge /
#           to hear / to conduct", "for (all) pretrial matters", "settlement conference", "report and
#           recommendation" (or findings and / recommended disposition), 636(c), "consent to proceed /
#           to the jurisdiction", "for all purposes". A bare mention of "magistrate" never counts.
#   Tier 3: neither (e.g. a referral made automatically by local rule or general order).
#   Phrases that are not referrals ("referred to as", "Internal deadline for referral to judge",
#   "refer to image", fee notices, ...) are removed first, and mail receipts are dropped
#   (referral_helpers.R, which has all the patterns).
#   Each matched entry (change 119, after the blind review of 500 entries):
#     clause     the referral clause: from the start of the sentence with the referral wording to 220
#                characters after it; the categories are read from it, not from the whole entry
#     level      "motion" (one motion referred: the clerk's "Motions referred to Magistrate Judge" tag,
#                or an order referring a motion; purpose from the motion's own name) or "case"
#     at_filing  0-1 days from filing (mostly automatic referrals / pairings)
#     categories (several possible; "primary" = the first in this order): ended, whole_case (the
#                whole case: all proceedings, final judgment, consent of the parties), all_pretrial,
#                dispositive, case_type (Social Security, habeas, prisoner, IFP), discovery, settlement,
#                nondispositive_motion, consent_notice (consent forms and notices, not a referral),
#                case_referred_unspecified (no purpose given), unclear
#   Per case: the FIRST CASE-LEVEL referral (not ended, not a consent notice): its category, days
#   from filing, whether at filing; or "(motion referrals only)" / "(only ended or consent-notice
#   entries)" / "(no referral language)".
#
# Review sample (for checking the rules by hand / with Claude): 400 tier-1 and 100 tier-2 entries at
# random (text up to 1,000 characters, and the referral clause), with judge names, party and counsel
# names, filer tags, emails, phone numbers, street addresses and case numbers replaced by [JUDGE], [PARTY],
# [NAME], ... Case IDs are replaced by a review_id; the
# key stays on FarmShare (referrals_review_key.rds).
#
# Outputs, in ~/scales_project/checks/ (CSVs have counts only and no names, except the redacted
# review sample):
#   referrals_1_judge_types.csv            referred names and cases by judge type
#   referrals_1_judge_types_by_court.csv   the same by court
#   referrals_2_tiers.csv                  cases by search tier
#   referrals_3_categories.csv             entries by category and level; cases by first case-level referral
#   referrals_4_timing.csv                 first referral: days from filing, by category
#   referrals_5_duration.csv               duration of the case by first-referral category
#   referrals_review_sample.csv            the redacted review sample (download this one)
#   referrals_entries.rds                  every matched entry with its case ID (stays on FarmShare)
#   referrals_review_key.rds               review_id -> case ID and entry (stays on FarmShare)
# Batch job: 1 CPU, 32G, under an hour (one scan of docket_entries.parquet).
# =============================================================================

r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))
source(file.path(r_dir, "00_sample.R"))
if (!file.exists(split_file)) stop("No holdout split yet - run 03_holdout.R first.")
checks_dir <- file.path(project_dir, "checks"); dir.create(checks_dir, showWarnings = FALSE)
save_csv <- function(x, name) write.csv(x, file.path(checks_dir, paste0("referrals_", name, ".csv")), row.names = FALSE)
ref_dir <- file.path(dirname(r_dir), "reference")
source(file.path(r_dir, "referral_helpers.R"))   # norm_words, the search patterns, cats, redact
n_sample <- 10000                       # cases; +/- 1 point on an overall percentage
n_review <- c(`1` = 400, `2` = 100)     # review-sample entries from tier 1 and tier 2
set.seed(226)
options(width = 200)
pct <- function(a, b) round(100 * a / b, 1)

# ---- The sample -----------------------------------------------------------------------
n_pop <- dbGetQuery(con, "SELECT count(*) AS n, count(*) FILTER (WHERE any_referral) AS n_ref FROM train_fjc
                          WHERE duration_capped_days IS NOT NULL AND event_observed")
cat(sprintf("Training cases that ended in court: %s; with a referral: %s (%.1f%%).\n",
            format(n_pop$n, big.mark = ","), format(n_pop$n_ref, big.mark = ","), 100 * n_pop$n_ref / n_pop$n))
s <- dbGetQuery(con, sprintf("
  WITH t AS (SELECT ucid, court, judge, start_date, duration_capped_days FROM train_fjc
             WHERE duration_capped_days IS NOT NULL AND event_observed AND any_referral
             ORDER BY hash(ucid || 'referrals226') LIMIT %d)
  SELECT t.*, CAST(c.referred_judges_json AS VARCHAR) AS rj
  FROM t LEFT JOIN (SELECT DISTINCT ON (ucid) ucid, referred_judges_json FROM '%s/cases.parquet') c USING (ucid)
  ORDER BY t.ucid", n_sample, pq))
cat(sprintf("Sample: %s cases.\n", format(nrow(s), big.mark = ",")))
s$start_date <- as.Date(s$start_date)

# ---- (1) Who the referred judges are ---------------------------------------------------
jdir <- read.csv(file.path(ref_dir, "fjc_district_judges.csv"), colClasses = "character", encoding = "UTF-8")
jdir$last_key <- vapply(jdir$last_name, function(x) paste(norm_words(x), collapse = ""), "")
art3 <- unique(paste(jdir$scales_court, jdir$last_key))

rj_names <- lapply(s$rj, function(x) {
  if (is.na(x) || !nzchar(trimws(x))) return(character(0))
  m <- regmatches(x, gregexpr('"([^"]+)"', x))[[1]]
  m <- trimws(gsub('^"|"$', "", m)); m[nchar(m) > 1]
})
judge_type_of <- function(name, court) {
  l <- tolower(name)
  if (grepl("magistrate|\\bm\\.? ?j\\.?\\b|\\busmj\\b", l)) return("magistrate")
  if (grepl("bankruptcy", l)) return("bankruptcy")
  if (grepl("district judge", l)) return("district judge")
  w <- norm_words(name)
  if (length(w)) for (k in 1:min(3, length(w)))
    if (paste(court, paste(tail(w, k), collapse = "")) %in% art3) return("district judge")
  "unidentified"
}
surname <- function(x) { w <- norm_words(x); if (length(w)) tail(w, 1) else NA_character_ }
rn <- do.call(rbind, lapply(seq_len(nrow(s)), function(i) if (length(rj_names[[i]]))
  data.frame(ucid = s$ucid[i], court = s$court[i], name = rj_names[[i]],
             type = vapply(rj_names[[i]], judge_type_of, "", court = s$court[i]),
             same_as_assigned = vapply(rj_names[[i]], function(n) identical(surname(n), surname(s$judge[i])), NA),
             stringsAsFactors = FALSE, row.names = NULL)))
types <- c("magistrate", "district judge", "bankruptcy", "unidentified")
s$n_referred <- lengths(rj_names)
for (ty in types) s[[paste0("has_", gsub(" ", "_", ty))]] <- s$ucid %in% rn$ucid[rn$type == ty]
t1 <- data.frame(type = types,
                 referred_names = as.vector(table(factor(rn$type, types))),
                 cases_with_one = vapply(types, function(ty) sum(s[[paste0("has_", gsub(" ", "_", ty))]]), 0L),
                 same_as_assigned_judge = vapply(types, function(ty) sum(rn$same_as_assigned[rn$type == ty]), 0L))
t1$pct_names <- pct(t1$referred_names, nrow(rn)); t1$pct_cases <- pct(t1$cases_with_one, nrow(s))
t1 <- rbind(t1, data.frame(type = "all", referred_names = nrow(rn), cases_with_one = sum(s$n_referred > 0),
                           same_as_assigned_judge = sum(rn$same_as_assigned), pct_names = 100, pct_cases = pct(sum(s$n_referred > 0), nrow(s))))
save_csv(t1, "1_judge_types")
cat("\n(1) Referred judges by type (a case can have several)\n"); print(t1, row.names = FALSE)
cat(sprintf("Referred judges per case: %s\n", paste(names(table(pmin(s$n_referred, 3))), table(pmin(s$n_referred, 3)), sep = ": ", collapse = "; ")))
t1c <- as.data.frame.matrix(table(rn$court, factor(rn$type, types))); t1c <- cbind(court = rownames(t1c), t1c)
t1c$pct_unidentified <- pct(t1c$unidentified, rowSums(t1c[, types])); t1c <- t1c[order(-rowSums(t1c[, types])), ]
save_csv(t1c, "1_judge_types_by_court")
cat("\nBy court (15 with the most referred names; all courts in the CSV)\n"); print(head(t1c, 15), row.names = FALSE)

# ---- (2) Referral language on the docket -------------------------------------------------
dbWriteTable(con, "referral_sample", s[, "ucid", drop = FALSE], temporary = TRUE, overwrite = TRUE)
sql_pat <- "refer|636|designat|pre-?trial|settlement conference|recommend|consent|all purposes"
e <- dbGetQuery(con, sprintf("SELECT e.ucid, e.entry_index, e.date_filed, left(e.docket_text, 1500) AS text
  FROM '%s/docket_entries.parquet' e SEMI JOIN referral_sample USING (ucid)
  WHERE regexp_matches(lower(e.docket_text), '%s') ORDER BY e.ucid, e.entry_index", pq, sql_pat))
cat(sprintf("\nDocket entries passing the first filter: %s.\n", format(nrow(e), big.mark = ",")))
e$date_filed <- as.Date(e$date_filed)
e <- e[!grepl(not_entry, tolower(e$text), perl = TRUE), ]
e$low <- gsub(cited_order, "\\1", gsub(not_ref, " ", tolower(e$text), perl = TRUE), perl = TRUE)
e$narrow <- grepl(narrow, e$low, perl = TRUE)
e$wide <- grepl(wide, e$low, perl = TRUE)
tier1_cases <- unique(e$ucid[e$narrow])
e$tier <- ifelse(e$narrow, 1L, ifelse(e$wide & !(e$ucid %in% tier1_cases), 2L, NA_integer_))
m <- e[!is.na(e$tier) & !(e$tier == 2L & e$ucid %in% tier1_cases), ]
s$tier <- ifelse(s$ucid %in% tier1_cases, 1L, ifelse(s$ucid %in% m$ucid, 2L, 3L))
t2 <- data.frame(tier = c("1 narrow", "2 wider (no tier-1 entry)", "3 no referral language"),
                 cases = as.vector(table(factor(s$tier, 1:3))),
                 entries = c(sum(m$tier == 1), sum(m$tier == 2), 0))
t2$pct_cases <- pct(t2$cases, nrow(s))
save_csv(t2, "2_tiers")
cat("\n(2) Cases by search tier\n"); print(t2, row.names = FALSE)

# Classification (referral_helpers.R): the referral clause, level (case / motion), at filing, categories
m <- merge(m, s[, c("ucid", "court", "start_date", "duration_capped_days")], by = "ucid")
m$days_from_filing <- as.integer(m$date_filed - m$start_date)
m <- m[order(m$ucid, m$entry_index), ]
m <- cbind(m, classify_referrals(m$low, m$days_from_filing))

# Per case: the first CASE-level referral (not ended, not a consent notice); otherwise say why there is none
is_ref <- m$level == "case" & !(m$primary %in% c("ended", "consent_notice"))
first <- m[is_ref, ]; first <- first[!duplicated(first$ucid), ]
s$first_category <- first$primary[match(s$ucid, first$ucid)]
s$first_category[is.na(s$first_category) & s$ucid %in% m$ucid[m$level == "motion"]] <- "(motion referrals only)"
s$first_category[is.na(s$first_category) & s$ucid %in% m$ucid] <- "(only ended or consent-notice entries)"
s$first_category[is.na(s$first_category)] <- "(no referral language)"
s$first_days <- first$days_from_filing[match(s$ucid, first$ucid)]
s$first_tier <- first$tier[match(s$ucid, first$ucid)]
s$first_at_filing <- first$at_filing[match(s$ucid, first$ucid)]
s$any_motion_referral <- s$ucid %in% m$ucid[m$level == "motion"]

t3 <- data.frame(category = cat_names,
                 entries_case_level = as.vector(table(factor(m$primary[m$level == "case"], cat_names))),
                 entries_motion_level = as.vector(table(factor(m$primary[m$level == "motion"], cat_names))),
                 cases_any_entry = vapply(cat_names, function(k) length(unique(m$ucid[m$primary == k])), 0L),
                 cases_first_case_referral = as.vector(table(factor(s$first_category, cat_names))),
                 first_at_filing = as.vector(table(factor(s$first_category[s$first_at_filing %in% TRUE], cat_names))),
                 first_tier1 = as.vector(table(factor(s$first_category[s$first_tier %in% 1], cat_names))))
t3$pct_cases_first <- pct(t3$cases_first_case_referral, nrow(s))
xtra <- c("(motion referrals only)", "(only ended or consent-notice entries)", "(no referral language)")
t3 <- rbind(t3, data.frame(category = xtra, entries_case_level = 0L, entries_motion_level = 0L, cases_any_entry = 0L,
                           cases_first_case_referral = as.vector(table(factor(s$first_category, xtra))), first_at_filing = 0L, first_tier1 = 0L,
                           pct_cases_first = pct(as.vector(table(factor(s$first_category, xtra))), nrow(s))))
save_csv(t3, "3_categories")
cat("\n(3) Primary category of each matched entry, by level; and per case, the first case-level referral\n"); print(t3, row.names = FALSE)
cat(sprintf("Entries: %d case-level, %d motion-level. Cases with any motion-level referral: %d (%.1f%%); first case-level referral at filing (0-1 days): %d.\n",
            sum(m$level == "case"), sum(m$level == "motion"), sum(s$any_motion_referral), pct(sum(s$any_motion_referral), nrow(s)), sum(s$first_at_filing %in% TRUE)))

band <- function(d) cut(d, c(-Inf, -1, 1, 7, 30, 180, 365, Inf), labels = c("before filing (date problem)", "0-1 days", "2-7", "8-30", "31-180", "181-365", "over 365"))
s$first_band <- as.character(band(s$first_days)); s$first_band[is.na(s$first_band) & s$first_category %in% cat_names] <- "no entry date"
w <- s[s$first_category %in% cat_names, ]
t4 <- as.data.frame.matrix(table(w$first_category, factor(w$first_band, c(levels(band(0)), "no entry date"))))
t4 <- cbind(category = rownames(t4), t4, median_days = vapply(rownames(t4), function(k) as.numeric(median(w$first_days[w$first_category == k], na.rm = TRUE)), 0))
t4 <- rbind(t4, cbind(category = "all", as.data.frame(t(colSums(t4[, -c(1, ncol(t4))]))), median_days = median(w$first_days, na.rm = TRUE)))
save_csv(t4, "4_timing")
cat("\n(4) First case-level referral: days from filing, by its category\n"); print(t4, row.names = FALSE)

t5 <- do.call(rbind, lapply(split(s$duration_capped_days, s$first_category), function(x)
  data.frame(cases = length(x), median_duration_days = median(x), p25 = quantile(x, .25, names = FALSE), p75 = quantile(x, .75, names = FALSE))))
t5 <- cbind(first_category = rownames(t5), t5); t5 <- t5[order(-t5$cases), ]
save_csv(t5, "5_duration")
cat("\n(5) Case duration (days) by the first case-level referral's category\n"); print(t5, row.names = FALSE)

# ---- Review sample, redacted -------------------------------------------------------------
pick <- unlist(lapply(names(n_review), function(t) { i <- which(m$tier == as.integer(t)); if (length(i) > n_review[[t]]) sample(i, n_review[[t]]) else i }))
rv <- m[pick, ]
pn <- dbGetQuery(con, sprintf("SELECT ucid, name FROM '%s/parties.parquet' p SEMI JOIN referral_sample USING (ucid) WHERE name IS NOT NULL", pq))
pn <- pn[pn$ucid %in% rv$ucid, ]
cn <- dbGetQuery(con, sprintf("SELECT ucid, name FROM '%s/counsel.parquet' p SEMI JOIN referral_sample USING (ucid) WHERE name IS NOT NULL", pq))
cn <- cn[cn$ucid %in% rv$ucid, ]
court_words <- lapply(split(c(rn$name, jdir$last_name), c(rn$court, jdir$scales_court)),
                      function(v) unique(unlist(lapply(v, norm_words))))
court_words <- court_words[unique(s$court)]; names(court_words) <- unique(s$court)
rv$review_id <- sprintf("R%03d", sample(nrow(rv)))
red1 <- function(x, i) { k <- match(rv$ucid[i], s$ucid); redact(x, rv$ucid[i], s$judge[k], rj_names[[k]], s$court[k]) }
rv$text_redacted <- vapply(seq_len(nrow(rv)), function(i) substr(red1(rv$text[i], i), 1, 1000), "")
rv$clause_redacted <- vapply(seq_len(nrow(rv)), function(i) substr(red1(rv$clause[i], i), 1, 600), "")
rv <- rv[order(rv$review_id), ]
save_csv(rv[, c("review_id", "tier", "court", "days_from_filing", "level", "at_filing", "primary", "categories", "clause_redacted", "text_redacted")], "review_sample")
saveRDS(rv[, c("review_id", "ucid", "entry_index")], file.path(checks_dir, "referrals_review_key.rds"))
saveRDS(list(sample = s[, setdiff(names(s), "rj")], referred_names = rn, entries = m[, setdiff(names(m), "low")]),
        file.path(checks_dir, "referrals_entries.rds"))
cat(sprintf("\nReview sample: %d entries (%d tier 1, %d tier 2), redacted.\n", nrow(rv), sum(rv$tier == 1), sum(rv$tier == 2)))
cat("Saved in", checks_dir, ": referrals_1_judge_types(_by_court).csv, referrals_2_tiers.csv, referrals_3_categories.csv,",
    "referrals_4_timing.csv, referrals_5_duration.csv, referrals_review_sample.csv; referrals_entries.rds and referrals_review_key.rds (keep on FarmShare)\n")
