# =============================================================================
# 02-e_referrals_by_court.R — how referrals and magistrate assignments vary across courts
# (Josh, 29 Nov 2026; change 120). TRAINING CASES ONLY; the holdout is not read.
#
# Cases: the OLS sample of 10-a (training cases that ended in court, run 4).
# Per court:
#   cases, pct_referred (any_referral TRUE), pct_assigned_magistrate (assigned judge a magistrate:
#   "Magistrate" in the name or judge_type "magistrate"), pct_referred_and_magistrate, pct_neither
#   (no referral and a non-magistrate judge), median duration with / without a referral
# Then, when 02-c has run (checks/referrals_entries.rds), each court's mix of the FIRST CASE-LEVEL
# referral in 02-c's random sample of 10,000 referred cases: settlement, all pretrial, discovery,
# dispositive, whole case, no purpose / unclear, motion referrals only, no referral language, ...
# (small courts have few sampled cases: n_sampled is shown; shares for courts with fewer than 30
# sampled cases are left blank).
# Outputs, in ~/scales_project/checks/ (court codes and counts only):
#   referrals_by_court.csv            rates by court, most cases first
#   referrals_by_court_purpose.csv    first-referral mix by court (needs 02-c's .rds)
#   Rscript ~/scales_setup/r/02-e_referrals_by_court.R     (login node is fine: a few minutes, ~8G)
# =============================================================================

r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))
source(file.path(r_dir, "00_sample.R"))
if (!file.exists(split_file)) stop("No holdout split yet - run 03_holdout.R first.")
checks_dir <- file.path(project_dir, "checks"); dir.create(checks_dir, showWarnings = FALSE)
options(width = 200)
pct <- function(a, b) round(100 * a / b, 1)

has_jt <- "judge_type" %in% dbGetQuery(con, "DESCRIBE SELECT * FROM train_fjc")$column_name
d <- dbGetQuery(con, sprintf("SELECT court, judge, %s AS judge_type, coalesce(any_referral, false) AS referred, duration_capped_days
  FROM train_fjc WHERE duration_capped_days IS NOT NULL AND event_observed", if (has_jt) "CAST(judge_type AS VARCHAR)" else "NULL"))
d$mj <- (d$judge_type %in% "magistrate") | grepl("magistrate", tolower(ifelse(is.na(d$judge), "", d$judge)))
cat(sprintf("OLS sample: %s cases; referred %.1f%%; assigned to a magistrate %.1f%%.\n",
            format(nrow(d), big.mark = ","), pct(sum(d$referred), nrow(d)), pct(sum(d$mj), nrow(d))))

t1 <- do.call(rbind, lapply(split(d, d$court), function(x) data.frame(
  court = x$court[1], cases = nrow(x),
  pct_referred = pct(sum(x$referred), nrow(x)),
  pct_assigned_magistrate = pct(sum(x$mj), nrow(x)),
  pct_referred_and_magistrate = pct(sum(x$referred & x$mj), nrow(x)),
  pct_neither = pct(sum(!x$referred & !x$mj), nrow(x)),
  median_days_referred = if (any(x$referred)) median(x$duration_capped_days[x$referred]) else NA,
  median_days_not_referred = if (any(!x$referred)) median(x$duration_capped_days[!x$referred]) else NA)))
t1 <- t1[order(-t1$cases), ]; rownames(t1) <- NULL
write.csv(t1, file.path(checks_dir, "referrals_by_court.csv"), row.names = FALSE)
cat("\nBy court (all", nrow(t1), "courts, most cases first)\n"); print(t1, row.names = FALSE)
q <- quantile(t1$pct_referred, c(0, .1, .25, .5, .75, .9, 1))
cat("\nShare referred across courts:", paste(names(q), q, sep = " ", collapse = "; "), "\n")
cat(sprintf("Courts with under 10%% referred: %d; over 90%%: %d. Courts where more cases are assigned to a magistrate than referred: %d.\n",
            sum(t1$pct_referred < 10), sum(t1$pct_referred > 90), sum(t1$pct_assigned_magistrate > t1$pct_referred)))

rf <- file.path(checks_dir, "referrals_entries.rds")
if (file.exists(rf)) {
  s <- readRDS(rf)$sample
  if (!"first_category" %in% names(s)) stop("referrals_entries.rds is from an older 02-c - rerun 02-c first.")
  lv <- c("settlement", "all_pretrial", "discovery", "dispositive", "case_type", "nondispositive_motion", "whole_case",
          "case_referred_unspecified", "unclear", "(motion referrals only)", "(only ended or consent-notice entries)", "(no referral language)")
  tab <- table(factor(s$court), factor(s$first_category, lv))
  t2 <- data.frame(court = rownames(tab), n_sampled = as.vector(rowSums(tab)))
  shares <- round(100 * tab / rowSums(tab), 1); shares[rowSums(tab) < 30, ] <- NA
  t2 <- cbind(t2, as.data.frame.matrix(shares))
  t2$pct_at_filing <- vapply(t2$court, function(cc) { x <- s[s$court == cc, ]; if (nrow(x) < 30) NA else pct(sum(x$first_at_filing %in% TRUE), nrow(x)) }, 0)
  t2 <- t2[order(-t2$n_sampled), ]; rownames(t2) <- NULL
  write.csv(t2, file.path(checks_dir, "referrals_by_court_purpose.csv"), row.names = FALSE)
  cat("\nFirst case-level referral by court, % of each court's sampled referred cases (02-c's sample; blank under 30 cases)\n")
  print(head(t2, 25), row.names = FALSE)
  cat("(all courts in the CSV)\n")
} else cat("\n02-c's referrals_entries.rds not found: the purpose-by-court table is skipped.\n")
cat("\nSaved", file.path(checks_dir, "referrals_by_court.csv"), if (file.exists(rf)) "and referrals_by_court_purpose.csv", "\n")
