# =============================================================================
# 02-d_data_checks_no_referral.R — in cases WITHOUT a referral (any_referral FALSE), how often does
# a magistrate judge show up on the docket, and in what role? (Josh, 29 Nov 2026; changes 118 and 119).
# TRAINING CASES ONLY; the holdout is not read. Companion to 02-c_data_checks_referrals.R.
#
# Why: any_referral is FALSE when the PACER header lists no referred judge. A magistrate can still
# have worked on the case (a referral never added to the header, or one that ended before the
# docket was collected; consent cases, where the magistrate is the ASSIGNED judge; settlement
# conferences; consent / declination forms; a magistrate paired with the case at filing).
#
# Sample: 10,000 cases (n_sample) at random (fixed order: hash of the case ID) from the training
# cases that ended in court with any_referral FALSE - the OLS sample of 10-a (run 4).
#
# Per case:
#   magistrate_word    an entry with the word "magistrate" (or "Mag. Judge")
#   mj_abbreviation    an entry with MJ / USMJ / M.J. (reported apart: "MJ" can be other things)
#   referral_language  02-c's tier-1 (narrow) referral wording (referral_helpers.R)
#   assigned_magistrate  the assigned judge is a magistrate ("Magistrate" in the name, or
#                      judge_type "magistrate" from 01_build_features)
# Kinds of mention (an entry with "magistrate" or MJ can have several):
#   consent_or_form    consent / declination forms, notice of the right to consent, 636(c)
#   assigned_paired    a magistrate assigned / designated / added / paired at filing
#   proceeding_before  a hearing or conference held before the magistrate (incl. minute entries)
#   order_by           an order signed / entered by the magistrate
#   report_rec         a report and recommendation (or findings and / recommended disposition)
#   settlement         settlement conference, mediation
#   discovery          discovery, motion to compel, protective order
#   objection_appeal   objections to, or appeal / review of, a magistrate's ruling
#   terminated         the magistrate terminated from the case
#   other              none of these
# Tables by court, by docket length (number of entries: longer dockets have more chances to
# mention anyone), and by duration band.
#
# (4) (change 119) The referral-language entries, classified as in 02-c (referral_helpers.R: level
# case / motion, categories): how many cases have a case-level referral entry the header doesn't show.
#
# Review samples: 200 cases with a mention, one mentioning entry each, at random; and (change 119) 200
# cases with referral language, one such entry each (possible missed referrals). Redacted as in 02-c
# (judge names - including the referred judges 02-c found, if its referrals_entries.rds is there -,
# party names, attorney names in parentheses, emails, phones, case numbers); case IDs replaced by a
# review_id, key kept on FarmShare.
#
# Outputs, in ~/scales_project/checks/:
#   noreferral_1_summary.csv        share of cases with each kind of mention
#   noreferral_2_by_court.csv       by court
#   noreferral_3_by_length.csv      by docket length and by duration band
#   noreferral_4_referral_language.csv   referral-language entries by level and category
#   noreferral_review_referral_language.csv   the second review sample (download)
#   noreferral_review_sample.csv    the redacted review sample (download this one)
#   noreferral_entries.rds          every matched entry with its case ID (stays on FarmShare)
#   noreferral_review_key.rds       review_id -> case ID and entry (stays on FarmShare)
# Batch job: 1 CPU, 32G, under an hour (one scan of docket_entries.parquet).
# =============================================================================

r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))
source(file.path(r_dir, "00_sample.R"))
if (!file.exists(split_file)) stop("No holdout split yet - run 03_holdout.R first.")
checks_dir <- file.path(project_dir, "checks"); dir.create(checks_dir, showWarnings = FALSE)
save_csv <- function(x, name) write.csv(x, file.path(checks_dir, paste0("noreferral_", name, ".csv")), row.names = FALSE)
ref_dir <- file.path(dirname(r_dir), "reference")
source(file.path(r_dir, "referral_helpers.R"))   # norm_words, not_ref, narrow, redact
n_sample <- 10000
n_review <- 200
set.seed(227)
options(width = 200)
pct <- function(a, b) round(100 * a / b, 1)

# ---- The sample -----------------------------------------------------------------------
has_jt <- "judge_type" %in% dbGetQuery(con, "DESCRIBE SELECT * FROM train_fjc")$column_name
s <- dbGetQuery(con, sprintf("SELECT ucid, court, judge, %s AS judge_type, start_date, duration_capped_days FROM train_fjc
  WHERE duration_capped_days IS NOT NULL AND event_observed AND NOT coalesce(any_referral, false)
  ORDER BY hash(ucid || 'noreferral226') LIMIT %d", if (has_jt) "CAST(judge_type AS VARCHAR)" else "NULL", n_sample))
s <- s[order(s$ucid), ]; s$start_date <- as.Date(s$start_date)
cat(sprintf("Sample: %s training cases that ended in court with no referral.\n", format(nrow(s), big.mark = ",")))
dbWriteTable(con, "noref_sample", s[, "ucid", drop = FALSE], temporary = TRUE, overwrite = TRUE)

ne <- dbGetQuery(con, sprintf("SELECT ucid, count(*) AS n_entries FROM '%s/docket_entries.parquet' SEMI JOIN noref_sample USING (ucid) GROUP BY ucid", pq))
s$n_entries <- ne$n_entries[match(s$ucid, ne$ucid)]; s$n_entries[is.na(s$n_entries)] <- 0L
e <- dbGetQuery(con, sprintf("SELECT e.ucid, e.entry_index, e.date_filed, left(e.docket_text, 1500) AS text
  FROM '%s/docket_entries.parquet' e SEMI JOIN noref_sample USING (ucid)
  WHERE regexp_matches(lower(e.docket_text), 'magistrate|mag\\. ?judge|\\bm\\.?j\\b|usmj|refer|636|consent')
  ORDER BY e.ucid, e.entry_index", pq))
cat(sprintf("Docket entries passing the first filter: %s; cases with no docket entries: %d.\n",
            format(nrow(e), big.mark = ","), sum(s$n_entries == 0)))

# ---- Flags and kinds ---------------------------------------------------------------------
e <- e[!grepl(not_entry, tolower(e$text), perl = TRUE), ]
e$days_from_filing <- as.integer(as.Date(e$date_filed) - s$start_date[match(e$ucid, s$ucid)])
e$low <- gsub(cited_order, "\\1", gsub(not_ref, " ", tolower(e$text), perl = TRUE), perl = TRUE)
mag_t <- "(the )?(hon\\.? |honorable )?(u\\.?s\\.? |united states )?magistrate"
e$magistrate_word <- grepl("\\bmagistrate\\b|\\bmag\\.? ?judge\\b", e$low, perl = TRUE)
e$mj_abbreviation <- grepl("\\busmj\\b|\\bm\\.j\\.|\\bmj\\b", e$low, perl = TRUE)
e$referral_language <- grepl(narrow, e$low, perl = TRUE)
kinds <- c(
  consent_or_form   = "consent|declin\\w*.{0,30}(magistrate|jurisdiction)|notice of (the )?(right to consent|availability)|\\bao ?85\\b|636\\s*\\(?\\s*c",
  assigned_paired   = paste0("magistrate judge.{0,60}\\b(is |was |has been )?(assigned|designated|added|paired)|(assigned|designated|paired) (to|with) ", mag_t,
                             "|magistrate judge assignment|random assignment of (a )?magistrate"),
  proceeding_before = paste0("before ", mag_t, "|proceedings held before|minute (entry|order).{0,60}magistrate"),
  order_by          = paste0("(signed|entered|ordered|issued|so ordered) by ", mag_t, "|magistrate judge'?s? (order|ruling|opinion)"),
  report_rec        = "report and recommendation|findings and recommendation|recommended disposition|\\br ?& ?r\\b",
  settlement        = "settlement|mediat",
  discovery         = "discover|motion to compel|protective order",
  objection_appeal  = "objection|appeal (of|from) (the )?magistrate|review of (the )?magistrate",
  terminated        = "magistrate.{0,60}terminated|terminat\\w*.{0,40}magistrate")
mention <- e$magistrate_word | e$mj_abbreviation
for (k in names(kinds)) e[[k]] <- mention & grepl(kinds[[k]], e$low, perl = TRUE)
e$other <- mention & !Reduce(`|`, e[, names(kinds)])
flags <- c("magistrate_word", "mj_abbreviation", "referral_language", names(kinds), "other")
for (f in flags) s[[f]] <- s$ucid %in% e$ucid[e[[f]]]
s$any_mention <- s$magistrate_word | s$mj_abbreviation
s$assigned_magistrate <- grepl("magistrate", tolower(ifelse(is.na(s$judge), "", s$judge))) |
                         (!is.na(s$judge_type) & s$judge_type == "magistrate")
s$n_mention_entries <- as.vector(table(factor(e$ucid[mention], s$ucid)))

rows <- c("any_mention", "magistrate_word", "mj_abbreviation", "referral_language", "assigned_magistrate", names(kinds), "other")
t1 <- data.frame(measure = rows, cases = vapply(rows, function(f) sum(s[[f]]), 0L))
t1$pct_cases <- pct(t1$cases, nrow(s))
t1$pct_of_cases_with_mention <- ifelse(t1$measure %in% c("any_mention", "assigned_magistrate"), NA, pct(t1$cases, sum(s$any_mention)))
t1 <- rbind(t1, data.frame(measure = c("mention but not assigned to a magistrate", "referral language and not assigned to a magistrate"),
                           cases = c(sum(s$any_mention & !s$assigned_magistrate), sum(s$referral_language & !s$assigned_magistrate)),
                           pct_cases = pct(c(sum(s$any_mention & !s$assigned_magistrate), sum(s$referral_language & !s$assigned_magistrate)), nrow(s)),
                           pct_of_cases_with_mention = NA))
save_csv(t1, "1_summary")
cat("\n(1) Cases without a referral: magistrate on the docket\n"); print(t1, row.names = FALSE)
cat(sprintf("Entries mentioning a magistrate per case with a mention: median %s, 90th percentile %s.\n",
            median(s$n_mention_entries[s$any_mention]), quantile(s$n_mention_entries[s$any_mention], .9, names = FALSE)))

by_grp <- function(g) do.call(rbind, lapply(split(s, g), function(x) data.frame(
  cases = nrow(x), pct_any_mention = pct(sum(x$any_mention), nrow(x)), pct_magistrate_word = pct(sum(x$magistrate_word), nrow(x)),
  pct_referral_language = pct(sum(x$referral_language), nrow(x)), pct_assigned_magistrate = pct(sum(x$assigned_magistrate), nrow(x)),
  pct_consent_or_form = pct(sum(x$consent_or_form), nrow(x)), pct_settlement = pct(sum(x$settlement), nrow(x)))))
t2 <- by_grp(s$court); t2 <- cbind(court = rownames(t2), t2); t2 <- t2[order(-t2$cases), ]
save_csv(t2, "2_by_court")
cat("\n(2) By court (15 with the most sample cases; all in the CSV)\n"); print(head(t2, 15), row.names = FALSE)
len_band <- cut(s$n_entries, c(-1, 10, 25, 50, 100, Inf), labels = c("0-10 entries", "11-25", "26-50", "51-100", "over 100"))
dur_band <- cut(s$duration_capped_days, c(-1, 90, 365, 730, Inf), labels = c("0-90 days", "91-365", "366-730", "over 730"))
in_order <- function(g, by) { x <- by_grp(g); x <- x[intersect(levels(g), rownames(x)), ]; x <- x[x$cases > 0, ]; cbind(by = by, band = rownames(x), x) }
t3 <- rbind(in_order(len_band, "docket length"), in_order(dur_band, "duration"))
save_csv(t3, "3_by_length")
cat("\n(3) By docket length and by duration\n"); print(t3, row.names = FALSE)

# ---- (4) The referral-language entries: possible referrals the header missed (change 119) ----
# Classified as in 02-c (referral_helpers.R): level (case / motion), at filing, categories.
rl <- e[e$referral_language, ]
cl <- classify_referrals(rl$low, rl$days_from_filing)
names(cl)[names(cl) %in% names(cats)] <- paste0("cat_", names(cl)[names(cl) %in% names(cats)])   # 02-d's "kinds" share two names
rl <- cbind(rl, cl)
rl_ref <- rl$level == "case" & !(rl$primary %in% c("ended", "consent_notice"))
s$case_level_referral <- s$ucid %in% rl$ucid[rl_ref]
s$motion_referral_only <- !s$case_level_referral & s$ucid %in% rl$ucid[rl$level == "motion"]
t4 <- data.frame(category = cat_names,
                 entries_case_level = as.vector(table(factor(rl$primary[rl$level == "case"], cat_names))),
                 entries_motion_level = as.vector(table(factor(rl$primary[rl$level == "motion"], cat_names))),
                 cases_any_entry = vapply(cat_names, function(k) length(unique(rl$ucid[rl$primary == k])), 0L))
t4 <- rbind(t4, data.frame(category = c("CASES with a case-level referral entry", "CASES with motion-level referral entries only"),
                           entries_case_level = NA, entries_motion_level = NA,
                           cases_any_entry = c(sum(s$case_level_referral), sum(s$motion_referral_only))))
t4$pct_cases <- pct(t4$cases_any_entry, nrow(s))
save_csv(t4, "4_referral_language")
cat("\n(4) Referral-language entries in cases with no referral in the header, by level and primary category\n"); print(t4, row.names = FALSE)

# ---- Review sample: one mentioning entry from each of n_review random cases, redacted ------
mc <- unique(e$ucid[mention]); mc <- if (length(mc) > n_review) sample(mc, n_review) else mc
rv <- do.call(rbind, lapply(mc, function(u) { i <- which(e$ucid == u & mention); e[if (length(i) > 1) sample(i, 1) else i, ] }))
rc <- unique(rl$ucid); rc <- if (length(rc) > n_review) sample(rc, n_review) else rc       # second sample: referral language
rv2 <- do.call(rbind, lapply(rc, function(u) { i <- which(rl$ucid == u); rl[if (length(i) > 1) sample(i, 1) else i, ] }))
pn <- dbGetQuery(con, sprintf("SELECT ucid, name FROM '%s/parties.parquet' p SEMI JOIN noref_sample USING (ucid) WHERE name IS NOT NULL", pq))
pn <- pn[pn$ucid %in% c(rv$ucid, rv2$ucid), ]
cn <- dbGetQuery(con, sprintf("SELECT ucid, name FROM '%s/counsel.parquet' p SEMI JOIN noref_sample USING (ucid) WHERE name IS NOT NULL", pq))
cn <- cn[cn$ucid %in% c(rv$ucid, rv2$ucid), ]
jdir <- read.csv(file.path(ref_dir, "fjc_district_judges.csv"), colClasses = "character", encoding = "UTF-8")
rf <- file.path(checks_dir, "referrals_entries.rds")              # referred judges 02-c found, by court
rn <- if (file.exists(rf)) readRDS(rf)$referred_names[, c("court", "name")] else data.frame(court = character(0), name = character(0))
court_words <- lapply(split(c(rn$name, jdir$last_name, s$judge[!is.na(s$judge)]), c(rn$court, jdir$scales_court, s$court[!is.na(s$judge)])),
                      function(v) unique(unlist(lapply(v, norm_words))))
court_words <- court_words[unique(s$court)]; names(court_words) <- unique(s$court)
rv <- merge(rv, s[, c("ucid", "court", "judge")], by = "ucid")
rv$kinds <- apply(as.matrix(rv[, c(names(kinds), "other")]), 1, function(z) paste(c(names(kinds), "other")[z], collapse = "; "))
rv$review_id <- sprintf("N%03d", sample(nrow(rv)))
rv$text_redacted <- vapply(seq_len(nrow(rv)), function(i)
  substr(redact(rv$text[i], rv$ucid[i], rv$judge[i], character(0), rv$court[i]), 1, 1000), "")
rv <- rv[order(rv$review_id), ]
save_csv(rv[, c("review_id", "court", "referral_language", "kinds", "text_redacted")], "review_sample")
# Second sample: one referral-language entry from each of n_review random cases (possible missed referrals)
rv2 <- merge(rv2, s[, c("ucid", "court", "judge", "assigned_magistrate")], by = "ucid")
rv2$review_id <- sprintf("F%03d", sample(nrow(rv2)))
rv2$text_redacted <- vapply(seq_len(nrow(rv2)), function(i)
  substr(redact(rv2$text[i], rv2$ucid[i], rv2$judge[i], character(0), rv2$court[i]), 1, 1000), "")
rv2$clause_redacted <- vapply(seq_len(nrow(rv2)), function(i)
  substr(redact(rv2$clause[i], rv2$ucid[i], rv2$judge[i], character(0), rv2$court[i]), 1, 600), "")
rv2 <- rv2[order(rv2$review_id), ]
save_csv(rv2[, c("review_id", "court", "days_from_filing", "assigned_magistrate", "level", "at_filing", "primary", "categories",
                 "clause_redacted", "text_redacted")], "review_referral_language")
saveRDS(rbind(rv[, c("review_id", "ucid", "entry_index")], rv2[, c("review_id", "ucid", "entry_index")]),
        file.path(checks_dir, "noreferral_review_key.rds"))
saveRDS(list(sample = s, entries = e[, setdiff(names(e), "low")], referral_entries = rl[, setdiff(names(rl), "low")]),
        file.path(checks_dir, "noreferral_entries.rds"))
cat(sprintf("\nReview samples: %d magistrate-mention entries and %d referral-language entries, one per case, redacted%s.\n",
            nrow(rv), nrow(rv2), if (nrow(rn)) " (using 02-c's referred judges too)" else " (02-c's referrals_entries.rds not found: its referred judges not used)"))
cat("Saved in", checks_dir, ": noreferral_1_summary.csv, noreferral_2_by_court.csv, noreferral_3_by_length.csv, noreferral_4_referral_language.csv,",
    "noreferral_review_sample.csv, noreferral_review_referral_language.csv; noreferral_entries.rds and noreferral_review_key.rds (keep on FarmShare)\n")
