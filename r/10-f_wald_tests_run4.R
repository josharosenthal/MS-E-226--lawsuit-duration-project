# =============================================================================
# 10-f_wald_tests_run4.R — joint Wald tests for 10-a's OLS (run 4, log(1 + duration)), with the
# full sandwich covariance matrices (Josh, 26 Nov 2026; change 114). TRAINING CASES ONLY.
#   Rscript ~/scales_setup/r/10-f_wald_tests_run4.R              fit, save V, run the tests
#   Rscript ~/scales_setup/r/10-f_wald_tests_run4.R reuse_vcov   run the tests from the saved V
# Refits 10-a's model as 10-a does (10-a's steps 1-8, then lm() on the non-aliased columns) and
# keeps the WHOLE sandwich::vcovCL matrices (HC1), clustered by court and by consolidation group,
# in models/reg/ols_run4_vcov.rds (about 45 MB each). Checks: coefficients equal 10-a's, and the
# square roots of the diagonals equal 10-a's SEs. Then the tests:
#   W = (R b)' (R V R')^-1 (R b), with k restrictions.
#   Court-clustered V: F = W / k on (k, courts - 1) degrees of freedom - used only when every
#     coefficient in the test has a usable court SE (>= 2 courts) and R V R' has full rank (with
#     94 courts, the court-clustered V has rank at most 93, so big blocks can't use it).
#   Otherwise group-clustered V: W on a chi-squared with k degrees of freedom.
#   Both versions are written where both can be computed; "reported" is court where usable.
# Families (Bonferroni and B-H at 0.05 within each family):
#   variable       one test per variable, H0: all its coefficients are 0 (30 main effects, the 3
#                  interactions), plus "court + judge_group" together
#   within_court   one test per court with >= 2 named judges, H0: its judges' durations don't
#                  differ (all judge coefficients equal; in a court with a reference judge, all 0)
# Output: models/reg/ols_run4_wald_tests.csv (courts by code; no judge names).
# Batch job: 1 CPU, 64G, ~3-4 h (same cost as 10-a: lm() on the dense design). Low priority.
# =============================================================================

alpha <- 0.05
r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))
code_10a <- readLines(file.path(r_dir, "10-a_ols_full_run4.R"))
k9 <- grep("# ---- Step 9.", code_10a, fixed = TRUE); if (length(k9) != 1) stop("Can't find step 9 in 10-a_ols_full_run4.R.")
eval(parse(text = code_10a[seq_len(k9 - 1)]))                    # 10-a's steps 1-8: d, X, y, grp, b, aliased
library(sandwich)
out_dir <- file.path(project_dir, "models", "reg")
vf <- file.path(out_dir, "ols_run4_vcov.rds")
ka <- setdiff(seq_len(ncol(X)), aliased)

if ("reuse_vcov" %in% commandArgs(TRUE)) {
  if (!file.exists(vf)) stop("No saved covariance matrices: ", vf)
  vv <- readRDS(vf)
  if (!identical(vv$terms, colnames(X)[ka])) stop("The saved covariance matrices are for different terms - stopping.")
  Vc <- vv$court; Vg <- vv$group
  cat("Using the saved covariance matrices.\n")
} else {
  Xd <- as.matrix(X[, ka, drop = FALSE])
  fit_lm <- lm(y ~ Xd - 1); rm(Xd); gc(verbose = FALSE)
  if (max(abs(coef(fit_lm) - b[ka])) > 1e-6) stop("lm() and the QR fit give different coefficients.")
  Vc <- vcovCL(fit_lm, cluster = d$court, type = "HC1")
  Vg <- vcovCL(fit_lm, cluster = d$cons_group, type = "HC1")
  rm(fit_lm); gc(verbose = FALSE)
  dimnames(Vc) <- dimnames(Vg) <- list(colnames(X)[ka], colnames(X)[ka])
  saveRDS(list(terms = colnames(X)[ka], court = Vc, group = Vg, n_courts = length(unique(d$court)),
               n_groups = length(unique(d$cons_group)), n_cases = nrow(X)), vf)
  cat("Saved the covariance matrices:", vf, "\n")
}

# Check against 10-a's SEs, if its file is there.
cf <- file.path(out_dir, "ols_run4_full_standalone_coefficients.csv")
if (file.exists(cf)) {
  co <- read.csv(cf, stringsAsFactors = FALSE)
  if (!identical(co$term, colnames(X))) stop("10-a's file has different terms - stopping.")
  gap <- max(abs(sqrt(pmax(diag(Vc), 0)) - co$se_cluster_court[ka]) / pmax(co$se_cluster_court[ka], 1e-12),
             abs(sqrt(pmax(diag(Vg), 0)) - co$se_cluster_group[ka]) / pmax(co$se_cluster_group[ka], 1e-12), na.rm = TRUE)
  cat(sprintf("Diagonals vs 10-a's SEs: largest relative difference %.2g\n", gap))
  if (gap > 1e-6) stop("The covariance matrices don't match 10-a's SEs - stopping.")
}

bk <- b[ka]; terms_k <- colnames(X)[ka]; grp_k <- grp[ka]
G <- length(unique(d$court))
court_id <- as.integer(factor(d$court)); court_names <- levels(factor(d$court))
col_court_set <- lapply(ka, function(j) unique(court_id[X@i[seq.int(X@p[j] + 1L, length.out = X@p[j + 1L] - X@p[j])] + 1L]))
n_courts_k <- lengths(col_court_set)

wald <- function(R, V) {                     # NA if R V R' isn't of full rank
  Rb <- as.vector(R %*% bk); M <- R %*% V %*% t(R)
  ev <- eigen(M, symmetric = TRUE, only.values = TRUE)$values
  if (min(ev) <= max(ev) * 1e-10) return(NA_real_)
  as.numeric(crossprod(Rb, solve(M, Rb)))
}
one_test <- function(family, test, R, court_ok) {
  kk <- nrow(R)
  Wg <- wald(R, Vg); pg <- pchisq(Wg, kk, lower.tail = FALSE)
  Wc <- if (court_ok) wald(R, Vc) else NA_real_
  Fc <- Wc / kk; pc <- pf(Fc, kk, G - 1, lower.tail = FALSE)
  use_c <- !is.na(Fc)
  data.frame(family = family, test = test, k = kk,
             vcov = ifelse(use_c, "court", "consolidation group"),
             statistic = ifelse(use_c, Fc, Wg), distribution = ifelse(use_c, sprintf("F(%d, %d)", kk, G - 1), sprintf("chi-squared(%d)", kk)),
             p_value = ifelse(use_c, pc, pg),
             F_court = Fc, p_court = pc, W_group = Wg, p_group = pg)
}
sel <- function(idx) { R <- matrix(0, length(idx), length(bk)); R[cbind(seq_along(idx), idx)] <- 1; R }

tests <- list()
for (v in setdiff(unique(grp_k), "(Intercept)")) {
  idx <- which(grp_k == v)
  tests[[length(tests) + 1]] <- one_test("variable", v, sel(idx), all(n_courts_k[idx] >= 2))
}
idx <- which(grp_k %in% c("court", "judge_group"))
tests[[length(tests) + 1]] <- one_test("variable", "court + judge_group", sel(idx), all(n_courts_k[idx] >= 2))

jidx <- which(grp_k == "judge_group" & n_courts_k == 1)
jcourt <- vapply(col_court_set[jidx], `[`, 1L, 1)
ref_courts <- if (exists("n_ref_courts") && n_ref_courts > 0)
  unique(court_id[as.character(d$judge_group) %in% judge_drop[seq_len(n_ref_courts)]]) else integer(0)
for (cc in sort(unique(jcourt))) {
  idx <- jidx[jcourt == cc]
  has_ref <- cc %in% ref_courts
  if (has_ref) R <- sel(idx)                                  # judges vs the court's busiest judge: all 0
  else {                                                      # judges vs "other": all equal to each other
    if (length(idx) < 2) next
    R <- matrix(0, length(idx) - 1, length(bk))
    for (r in seq_len(length(idx) - 1)) { R[r, idx[1]] <- -1; R[r, idx[r + 1]] <- 1 }
  }
  tt <- one_test("within_court", court_names[cc], R, FALSE)
  tt$test_detail <- if (has_ref) "judges vs the court's busiest judge (all 0)" else "judges equal to each other"
  tests[[length(tests) + 1]] <- tt
}
res <- do.call(rbind, lapply(tests, function(z) { if (is.null(z$test_detail)) z$test_detail <- ""; z }))
for (fam in unique(res$family)) {
  i <- res$family == fam & !is.na(res$p_value)
  res$m_family[res$family == fam] <- sum(i)
  res$p_bonferroni[i] <- p.adjust(res$p_value[i], "bonferroni"); res$p_bh[i] <- p.adjust(res$p_value[i], "BH")
}
res$sig_raw <- res$p_value < alpha; res$sig_bonferroni <- res$p_bonferroni < alpha; res$sig_bh <- res$p_bh < alpha
f <- file.path(out_dir, "ols_run4_wald_tests.csv"); write.csv(res, f, row.names = FALSE)

options(width = 200)
cat("\nJoint tests, one per variable (and court + judge_group):\n")
print(res[res$family == "variable", c("test", "k", "vcov", "statistic", "distribution", "p_value", "sig_bonferroni", "sig_bh")], row.names = FALSE)
w <- res[res$family == "within_court", ]
cat(sprintf("\nWithin-court judge tests: %d courts; significant raw %d, Bonferroni %d, B-H %d (%d not computable)\n",
            nrow(w), sum(w$sig_raw, na.rm = TRUE), sum(w$sig_bonferroni, na.rm = TRUE), sum(w$sig_bh, na.rm = TRUE), sum(is.na(w$p_value))))
cat("\nSaved", f, "\n")
