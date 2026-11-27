# =============================================================================
# 10-e_multiple_testing_run4.R — Part 2, 3(d): Bonferroni and Benjamini-Hochberg corrections of
# the coefficient p-values from 10-a's training fit (Josh, 26 Nov 2026; change 113).
# Reads 10-a's output only: no data, no refit, seconds. Runs on a Mac too:
#   Rscript ~/scales_setup/r/10-e_multiple_testing_run4.R
#   Rscript r/10-e_multiple_testing_run4.R path/to/ols_run4_full_standalone_coefficients.csv
# Tests: one per coefficient (H0: coefficient = 0), the p-values in 10-a's file (sandwich SEs:
# court-clustered where usable, otherwise consolidation group). Not tested: the intercept and the
# aliased terms (no estimate).
# Two families, each corrected on its own:
#   all            every tested coefficient
#   no_judges      every tested coefficient except the judge_group dummies
# Bonferroni at alpha = 0.05 (family-wise error); Benjamini-Hochberg at q = 0.05 (false discovery
# rate). Adjusted p-values from p.adjust(); significant when the adjusted p-value < 0.05.
# Outputs (next to the input file):
#   ols_run4_multiple_testing.csv          per term: raw p, and for each family the adjusted
#                                          p-values and significance (blank where not in the family)
#   ols_run4_multiple_testing_summary.csv  per family and variable: tests, significant raw /
#                                          Bonferroni / B-H
# =============================================================================

alpha <- 0.05
a <- commandArgs(TRUE)
f <- if (length(a)) a[1] else file.path(path.expand(Sys.getenv("SCALES_PROJECT", "~/scales_project")),
                                        "models", "reg", "ols_run4_full_standalone_coefficients.csv")
if (!file.exists(f)) stop("10-a's coefficients file isn't there: ", f)
co <- read.csv(f, stringsAsFactors = FALSE)
tested <- co$term != "(Intercept)" & !co$aliased & !is.na(co$p_value)
families <- list(all = tested, no_judges = tested & co$group != "judge_group")

out <- co[c("term", "group", "coefficient", "se_reported", "se_type", "p_value")]
out$tested <- tested
out$sig_raw <- ifelse(tested, co$p_value < alpha, NA)
summ <- list()
for (fam in names(families)) {
  i <- families[[fam]]; m <- sum(i)
  pb <- ph <- rep(NA_real_, nrow(co))
  pb[i] <- p.adjust(co$p_value[i], "bonferroni"); ph[i] <- p.adjust(co$p_value[i], "BH")
  out[[paste0("p_bonferroni_", fam)]] <- pb; out[[paste0("sig_bonferroni_", fam)]] <- ifelse(i, pb < alpha, NA)
  out[[paste0("p_bh_", fam)]] <- ph;         out[[paste0("sig_bh_", fam)]] <- ifelse(i, ph < alpha, NA)
  cat(sprintf("Family %-9s m = %4d tests; Bonferroni cut-off p < %.2e. Significant: raw %d, Bonferroni %d, B-H %d\n",
              fam, m, alpha / m, sum(co$p_value[i] < alpha), sum(pb[i] < alpha), sum(ph[i] < alpha)))
  idx <- which(i)
  summ[[fam]] <- do.call(rbind, lapply(split(idx, co$group[idx]), function(j) data.frame(
    family = fam, m_family = m, group = co$group[j[1]], tests = length(j),
    sig_raw = sum(co$p_value[j] < alpha), sig_bonferroni = sum(pb[j] < alpha), sig_bh = sum(ph[j] < alpha))))
}
summ <- do.call(rbind, summ); rownames(summ) <- NULL
o1 <- file.path(dirname(f), "ols_run4_multiple_testing.csv"); o2 <- file.path(dirname(f), "ols_run4_multiple_testing_summary.csv")
write.csv(out, o1, row.names = FALSE); write.csv(summ, o2, row.names = FALSE)
options(width = 200)
cat("\nBy variable:\n"); print(summ, row.names = FALSE)
cat("\nSaved", o1, "\n     ", o2, "\n")
