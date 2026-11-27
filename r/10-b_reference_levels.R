# =============================================================================
# 10-b_reference_levels.R — what the intercept of 10-a's OLS stands for: each variable's reference
# (left-out) level, and how the judge coefficients are measured in each court (Josh, 23 Nov 2026;
# change 110). TRAINING CASES ONLY; the holdout is not read. No model is fitted.
#   Rscript ~/scales_setup/r/10-b_reference_levels.R
# Runs 10-a_ols_full_run4.R's steps 1-6 as they are (the cases, the variables, the run 4 recode,
# the reference rules), so the references here are exactly the ones the fit used, then stops
# before the design matrix. A few minutes and a few GB: fine as a small batch job.
# Outputs (in ~/scales_project/models/reg/):
#   ols_run4_reference_levels.csv          one row per variable: its reference level, how many
#                                          cases are at it, how many levels it has
#   ols_run4_judge_reference_by_court.csv  one row per court: its cases, how many are in the
#                                          cross-court judge level ("other"), its named judges,
#                                          and what its judge coefficients are measured against
#   ols_run4_reference_judges.rds          the reference judges' names (court, judge, cases);
#                                          judge names stay in .rds files, so not in the CSVs
# Also checks the references against 10-a's coefficients file if it is there (no reference level
# should have a coefficient; every other level should).
# =============================================================================

r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))

# ---- 10-a's steps 1-6 ----------------------------------------------------------------------
# Everything in 10-a before "# The design matrix:" (which starts step 6's last part): sources
# 00_sample.R, reads the training cases, codes missing values, applies the run 4 recode, sets
# each category's reference (its most common level) and picks the judge columns to leave out.
code <- readLines(file.path(r_dir, "10-a_ols_full_run4.R"))
stop_at <- grep("^# The design matrix:", code)
if (length(stop_at) != 1) stop("Can't find the start of the design matrix in 10-a_ols_full_run4.R.")
eval(parse(text = code[seq_len(stop_at - 1)]))
# From here: d (cases), counts, categories, interactions, fac (the factors, reference first),
# ct (each case's court), jgf (judge_group), nested / cross (judge levels within one court /
# spanning courts), only_nested (courts whose cases all have a judge of that court),
# judge_drop (the judge levels left out; the last is the cross-court one), n_ref_courts.

out_dir <- file.path(project_dir, "models", "reg"); dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
n <- nrow(d)
cross_ref <- if (length(cross)) tail(judge_drop, 1) else NA_character_

# ---- 1. Reference level of each variable --------------------------------------------------------
rows <- list()
for (v in counts)
  rows[[v]] <- data.frame(variable = v, kind = "count, as log(1 + count)",
                          reference = "0 (log(1 + 0) = 0)", n_cases_at_reference = sum(d[[v]] == 0),
                          n_levels = NA_integer_, note = "the intercept is a case with this count at 0")
for (v in categories) {
  if (!v %in% names(fac)) {
    rows[[v]] <- data.frame(variable = v, kind = "category", reference = "(one level only)", n_cases_at_reference = NA,
                            n_levels = 1L, note = "one level only - not in the model"); next }
  f <- fac[[v]]
  if (v == "judge_group") {
    rows[[v]] <- data.frame(variable = v, kind = "category (judges nested in courts)",
                            reference = cross_ref, n_cases_at_reference = sum(jgf == cross_ref),
                            n_levels = nlevels(f),
                            note = sprintf("plus each of %d court(s)' busiest judge (names in the .rds); see the by-court file", n_ref_courts))
  } else {
    rows[[v]] <- data.frame(variable = v, kind = "category", reference = levels(f)[1],
                            n_cases_at_reference = sum(f == levels(f)[1]), n_levels = nlevels(f),
                            note = "most common level")
  }
}
for (pr in interactions) {
  label <- paste(pr, collapse = " x ")
  rows[[label]] <- data.frame(variable = label, kind = "interaction",
    reference = if (all(pr %in% counts)) "product of the two centred logs = 0 (each count at its mean log)"
                else "any cell with either variable's reference level",
    n_cases_at_reference = NA, n_levels = NA_integer_,
    note = if (all(pr %in% counts)) "centred, so the main effects are at the average log counts"
           else "those cells are covered by the main effects")
}
ref <- do.call(rbind, rows); rownames(ref) <- NULL
ref$share_at_reference <- round(ref$n_cases_at_reference / n, 4)
ref <- ref[c("variable", "kind", "reference", "n_cases_at_reference", "share_at_reference", "n_levels", "note")]

# ---- 2. Judge comparisons, court by court -----------------------------------------------------
# In a court with cases in a cross-court level (a level that isn't "court | judge"), the court
# dummy is set by that court's cases at the cross-court reference ("other"), so its judge
# coefficients compare each judge with that court's "other" cases. In a court whose cases all
# have a named judge of that court, the busiest judge is left out and the others are compared
# with that judge.
courts <- sort(unique(ct))
ref_judge_court <- vapply(judge_drop[seq_len(n_ref_courts)], function(j) unique(ct[jgf == j]), "")
by_court <- do.call(rbind, lapply(courts, function(cc) {
  i <- ct == cc
  named <- intersect(nested, unique(as.character(jgf[i])))
  has_ref_judge <- cc %in% ref_judge_court
  rj <- if (has_ref_judge) names(ref_judge_court)[ref_judge_court == cc] else NA
  data.frame(court = cc, n_cases = sum(i),
             n_other = sum(jgf[i] == cross_ref),
             share_other = round(mean(jgf[i] == cross_ref), 4),
             n_other_cross_levels = sum(jgf[i] %in% setdiff(cross, cross_ref)),
             n_named_judges = length(named),
             n_judge_coefficients = length(named) - has_ref_judge,
             judge_reference = if (has_ref_judge) "the court's busiest judge (name in the .rds)"
                               else if (sum(jgf[i] == cross_ref) > 0) "the court's \"other\" cases"
                               else "no \"other\" cases: through the other cross-court levels",
             n_cases_reference_judge = if (has_ref_judge) sum(jgf[i] == rj) else NA_integer_)
}))
ref_judges <- data.frame(court = unname(ref_judge_court), judge = names(ref_judge_court),
                         n_cases = vapply(names(ref_judge_court), function(j) sum(jgf == j), 1L),
                         row.names = NULL)

write.csv(ref, file.path(out_dir, "ols_run4_reference_levels.csv"), row.names = FALSE)
write.csv(by_court, file.path(out_dir, "ols_run4_judge_reference_by_court.csv"), row.names = FALSE)
saveRDS(ref_judges, file.path(out_dir, "ols_run4_reference_judges.rds"))

# ---- 3. Check against 10-a's coefficients, if they are there ----------------------------------
cf <- file.path(out_dir, "ols_run4_full_standalone_coefficients.csv")
if (file.exists(cf)) {
  terms <- read.csv(cf)$term
  bad <- character(0)
  for (v in setdiff(names(fac), "judge_group")) {
    lv <- levels(fac[[v]])
    if (paste0(v, lv[1]) %in% terms) bad <- c(bad, sprintf("%s: the reference level has a coefficient", v))
    miss <- sum(!paste0(v, lv[-1]) %in% terms)
    if (miss) bad <- c(bad, sprintf("%s: %d non-reference level(s) without a coefficient", v, miss))
  }
  if (any(paste0("judge_group", judge_drop) %in% terms)) bad <- c(bad, "judge_group: a reference judge level has a coefficient")
  cat(if (length(bad)) paste0("Check against 10-a's coefficients - MISMATCH:\n  ", paste(bad, collapse = "\n  "), "\n")
      else "Check against 10-a's coefficients: references agree (none has a coefficient; every other level has one).\n")
} else cat("10-a's coefficients file isn't here, so the check against it was skipped.\n")

# ---- Print ---------------------------------------------------------------------------------------
options(width = 250)
cat(sprintf("\nReference levels (%s training cases that ended in court):\n", format(n, big.mark = ",")))
print(ref[c("variable", "reference", "n_cases_at_reference", "share_at_reference", "n_levels")], row.names = FALSE, right = FALSE)
nm <- setdiff(cross, cross_ref)
cat(sprintf("\njudge_group levels that span courts: %d (reference \"%s\")%s\n", length(cross), cross_ref,
            if (length(nm)) sprintf("; the others: %s", paste(ifelse(grepl("|", nm, fixed = TRUE), "(a judge-style label)", nm), collapse = ", ")) else ""))
cat("\nWhat each court's judge coefficients are measured against:\n")
print(table(by_court$judge_reference))
cat("\nCases in \"other\" per court (courts measured against their \"other\" cases):\n")
o <- by_court$n_other[by_court$judge_reference == "the court's \"other\" cases"]
if (length(o)) {
  print(summary(o))
  for (k in c(20, 50, 100)) cat(sprintf("  courts with fewer than %d \"other\" cases: %d\n", k, sum(o < k)))
}
cat("\nSaved:", file.path(out_dir, c("ols_run4_reference_levels.csv", "ols_run4_judge_reference_by_court.csv", "ols_run4_reference_judges.rds")), sep = "\n  ")
