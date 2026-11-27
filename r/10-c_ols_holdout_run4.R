# =============================================================================
# 10-c_ols_holdout_run4.R — Part 2, 3(b): the SAME OLS as 10-a (run 4, log(1 + duration)) fitted
# on the HOLDOUT, and compared with the training fit (Josh, 26 Nov 2026; change 111).
#   Rscript ~/scales_setup/r/10-c_ols_holdout_run4.R use_holdout
# Without the word use_holdout it stops before reading anything. Each run adds a line to
# models/holdout/holdout_use_log.csv.
#
# "Keep that specification fixed when fitting it to each sample" (Part 2 handout): the holdout
# design has exactly 10-a's columns - the same variables, the same reference levels, the same
# judge levels and judge reference rule, the same interaction cells, and the count product centred
# at the TRAINING means. How it does that: it runs 10-a's steps 1-7 on the training cases (so
# every choice is 10-a's own), runs 10-a's steps 3-5 again on the holdout cases (same SQL, same
# missing-value coding, same run 4 recode), and builds the holdout columns from the training
# levels. Self-check: the same builder applied to the training cases must reproduce 10-a's
# design exactly, or the script stops.
#   - A holdout case at a level the training cases don't have (no column for it) is dropped and
#     counted. Judges can't be unseen: a judge with < 20 training cases is already "other".
#   - A training column with no holdout cases (e.g. a judge with no holdout cases) is all zero in
#     the holdout, so it isn't estimable there (aliased, no SE).
#   - Holdout SEs: sandwich::vcovCL (HC1), clustered by court where the column is in >= 2 holdout
#     courts, otherwise by consolidation group, exactly as 10-a.
# Training numbers are read from 10-a's output (not refitted).
# Outputs (models/reg/):
#   ols_run4_holdout_coefficients.csv   the holdout fit, in 10-a's format (+ CI columns)
#   ols_run4_train_vs_holdout.csv       per term: training and holdout coefficient, SE, 95% CI,
#                                       p-value, cases; sign agreement; significant in both / one /
#                                       neither (p < 0.05, uncorrected, as part (a)); whether the
#                                       training estimate is inside the holdout CI
# Batch job: 1 CPU, 32G (the holdout dense design is about 1.2 GB per copy), ~2 h.
# =============================================================================

if (!("use_holdout" %in% commandArgs(TRUE)))
  stop("This script fits on the HOLDOUT. Run it with the word use_holdout:\n",
       "  Rscript ~/scales_setup/r/10-c_ols_holdout_run4.R use_holdout")
alpha <- 0.05
few_cases <- 20                                   # flag holdout estimates from fewer cases than this

r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))
code_10a <- readLines(file.path(r_dir, "10-a_ols_full_run4.R"))
line_of <- function(marker) { k <- grep(marker, code_10a, fixed = TRUE)
  if (length(k) != 1) stop(sprintf("Can't find \"%s\" in 10-a_ols_full_run4.R.", marker)); k }

# ---- 1. 10-a's steps 1-7 on the training cases ----------------------------------------------------
eval(parse(text = code_10a[seq_len(line_of("# ---- Step 8. Fit OLS") - 1)]))
X_tr <- X; grp_tr <- grp; d_tr <- d; cols <- colnames(X_tr)
library(sandwich)

# Builds 10-a's columns for any set of cases, from the TRAINING levels, references and means.
make_design <- function(dd) {
  fh <- lapply(setNames(names(fac), names(fac)), function(v) factor(as.character(dd[[v]]), levels = levels(fac[[v]])))
  dfh <- data.frame(fh, check.names = FALSE)
  lc <- lapply(setNames(counts, counts), function(v) log1p(dd[[v]]))
  for (v in counts) dfh[[v]] <- lc[[v]]
  blocks <- list(sparse.model.matrix(reformulate(names(dfh)), dfh, contrasts.arg = ctr))
  for (pr in interactions) {
    a <- pr[1]; b2 <- pr[2]; label <- paste(a, "x", b2); tc <- cols[grp_tr == label]
    if (all(pr %in% counts)) {
      z <- (lc[[a]] - mean(logc[[a]])) * (lc[[b2]] - mean(logc[[b2]]))          # training means
      Z <- Matrix(z, ncol = 1, sparse = TRUE, dimnames = list(NULL, label))
    } else {
      nm <- paste0(label, ": ", as.character(fh[[a]]), " | ", as.character(fh[[b2]]))
      j <- match(nm, tc); i <- which(!is.na(j))
      Z <- sparseMatrix(i = i, j = j[i], x = 1, dims = c(nrow(dd), length(tc)), dimnames = list(NULL, tc))
    }
    blocks <- c(blocks, Z)
  }
  A <- do.call(cbind, blocks)
  miss <- setdiff(cols, colnames(A))
  if (length(miss)) stop(sprintf("%d training column(s) couldn't be rebuilt, e.g. %s", length(miss), miss[1]))
  as(A[, cols, drop = FALSE], "CsparseMatrix")
}
chk <- make_design(d_tr)
if (!identical(dim(chk), dim(X_tr)) || max(abs(chk - X_tr)) > 1e-12)
  stop("Self-check failed: the builder doesn't reproduce 10-a's training design - stopping.")
cat("Self-check: the column builder reproduces 10-a's training design exactly.\n")
rm(chk)

# ---- 2. The holdout cases: 10-a's steps 3-5, reading the holdout ------------------------------
dbExecute(con, "CREATE OR REPLACE TEMP VIEW holdout_fjc AS SELECT * FROM analysis_fjc WHERE is_holdout = TRUE")
s35 <- code_10a[line_of("# ---- Step 3.") : (line_of("# ---- Step 6.") - 1)]
if (sum(grepl("FROM train_fjc", s35, fixed = TRUE)) != 1) stop("10-a's step 3 doesn't read train_fjc in one place - stopping.")
s35 <- gsub("training cases", "holdout cases", gsub("FROM train_fjc", "FROM holdout_fjc", s35, fixed = TRUE), fixed = TRUE)
he <- new.env()
eval(parse(text = s35), envir = he)
dh <- he$d; yh <- he$y
if (!nrow(dh)) stop("No holdout cases found (analysis_fjc with is_holdout = TRUE) - stopping.")
if (length(intersect(dh$ucid, d_tr$ucid))) stop("Holdout and training cases overlap - stopping.")

unseen <- vapply(names(fac), function(v) !(as.character(dh[[v]]) %in% levels(fac[[v]])), logical(nrow(dh)))
if (!is.matrix(unseen)) unseen <- matrix(unseen, nrow = nrow(dh))
drop_h <- rowSums(unseen) > 0
if (any(drop_h)) {
  cat(sprintf("Dropped %d holdout case(s) at a level with no training column:\n", sum(drop_h)))
  u <- colSums(unseen); print(u[u > 0])
}
dh <- dh[!drop_h, ]; yh <- yh[!drop_h]
Xh <- make_design(dh)
cat(sprintf("Holdout design: %s cases x %d columns (10-a's columns).\n", format(nrow(Xh), big.mark = ","), ncol(Xh)))

# ---- 3. Fit on the holdout: 10-a's QR, then sandwich ---------------------------------------------
q <- qr(as.matrix(crossprod(Xh)), tol = 1e-9)
bh <- qr.coef(q, as.vector(crossprod(Xh, yh))); bh[is.na(bh)] <- 0
al_h <- setdiff(seq_len(ncol(Xh)), q$pivot[seq_len(q$rank)])
res_h <- yh - as.vector(Xh %*% bh)
cat(sprintf("Holdout R-squared %.4f; %d column(s) not estimable (aliased or no holdout cases).\n",
            1 - sum(res_h^2) / sum((yh - mean(yh))^2), length(al_h)))
ka <- setdiff(seq_len(ncol(Xh)), al_h)
Xd <- as.matrix(Xh[, ka, drop = FALSE])
fit_lm <- lm(yh ~ Xd - 1); rm(Xd); gc(verbose = FALSE)
if (max(abs(coef(fit_lm) - bh[ka])) > 1e-6) stop("lm() and the QR fit give different coefficients.")
sw_se <- function(cluster) { se <- rep(NA_real_, ncol(Xh)); se[ka] <- sqrt(pmax(diag(vcovCL(fit_lm, cluster = cluster, type = "HC1")), 0)); se }
se_court <- sw_se(dh$court); se_group <- sw_se(dh$cons_group)
rm(fit_lm); gc(verbose = FALSE)

col_cases  <- function(M) diff(M@p)                                    # cases with a non-zero value
col_courts <- function(M, court) { id <- as.integer(factor(court))
  vapply(seq_len(ncol(M)), function(j) length(unique(id[M@i[seq.int(M@p[j] + 1L, length.out = M@p[j + 1L] - M@p[j])] + 1L])), 1L) }
G_h <- length(unique(dh$court)); G_tr <- length(unique(d_tr$court))
n_courts_h <- col_courts(Xh, dh$court)
ho <- data.frame(term = cols, group = grp_tr, coefficient = ifelse(seq_along(cols) %in% al_h, NA, bh),
                 se_cluster_court = se_court, n_courts = n_courts_h, se_usable = n_courts_h >= 2,
                 se_cluster_group = se_group, aliased = seq_along(cols) %in% al_h, n_cases = col_cases(Xh))
ho$se_reported <- ifelse(ho$se_usable, ho$se_cluster_court, ho$se_cluster_group)
ho$se_type <- ifelse(ho$se_usable, "court", "consolidation group")
crit_h <- ifelse(ho$se_usable, qt(1 - alpha / 2, G_h - 1), qnorm(1 - alpha / 2))
ho$t_value <- ho$coefficient / ho$se_reported
ho$p_value <- ifelse(ho$se_usable, 2 * pt(-abs(ho$t_value), G_h - 1), 2 * pnorm(-abs(ho$t_value)))
ho$ci_low <- ho$coefficient - crit_h * ho$se_reported; ho$ci_high <- ho$coefficient + crit_h * ho$se_reported

# ---- 4. Compare with the training fit (10-a's output) --------------------------------------------
tf <- file.path(project_dir, "models", "reg", "ols_run4_full_standalone_coefficients.csv")
if (!file.exists(tf)) stop("10-a's coefficients file isn't there: ", tf)
tr <- read.csv(tf, stringsAsFactors = FALSE)
if (!identical(tr$term, cols)) stop("10-a's coefficients file has different terms from the design rebuilt here - stopping.")
tr$coefficient[tr$aliased] <- NA
crit_tr <- ifelse(tr$se_usable, qt(1 - alpha / 2, G_tr - 1), qnorm(1 - alpha / 2))
cmp <- data.frame(term = cols, group = grp_tr,
  coef_train = tr$coefficient, se_train = tr$se_reported, se_type_train = tr$se_type,
  ci_low_train = tr$coefficient - crit_tr * tr$se_reported, ci_high_train = tr$coefficient + crit_tr * tr$se_reported,
  p_train = tr$p_value, n_cases_train = col_cases(X_tr),
  coef_holdout = ho$coefficient, se_holdout = ho$se_reported, se_type_holdout = ho$se_type,
  ci_low_holdout = ho$ci_low, ci_high_holdout = ho$ci_high, p_holdout = ho$p_value, n_cases_holdout = ho$n_cases)
both <- !is.na(cmp$coef_train) & !is.na(cmp$coef_holdout) & !is.na(cmp$p_train) & !is.na(cmp$p_holdout)
cmp$sign_agrees <- ifelse(both, sign(cmp$coef_train) == sign(cmp$coef_holdout), NA)
cmp$significance <- ifelse(!both, "not estimable in both",
  ifelse(cmp$p_train < alpha & cmp$p_holdout < alpha, "both",
  ifelse(cmp$p_train < alpha, "training only", ifelse(cmp$p_holdout < alpha, "holdout only", "neither"))))
cmp$train_estimate_in_holdout_ci <- ifelse(both, cmp$coef_train >= cmp$ci_low_holdout & cmp$coef_train <= cmp$ci_high_holdout, NA)
cmp$few_holdout_cases <- cmp$n_cases_holdout < few_cases & cmp$group != "(Intercept)" & !(cmp$group %in% c(counts, "n_parties x n_defendants"))

out_dir <- file.path(project_dir, "models", "reg")
write.csv(ho, file.path(out_dir, "ols_run4_holdout_coefficients.csv"), row.names = FALSE)
write.csv(cmp, file.path(out_dir, "ols_run4_train_vs_holdout.csv"), row.names = FALSE)

hdir <- file.path(project_dir, "models", "holdout"); dir.create(hdir, showWarnings = FALSE, recursive = TRUE)
logf <- file.path(hdir, "holdout_use_log.csv")
write.table(data.frame(time = format(Sys.time(), "%Y-%m-%d %H:%M:%S"), outcome = "log_duration (OLS refit, 10-c)", set = "reg_run4",
                       model_md5 = unname(tools::md5sum(file.path(r_dir, "10-c_ols_holdout_run4.R"))), n_holdout = nrow(dh)),
            logf, sep = ",", row.names = FALSE, col.names = !file.exists(logf), append = file.exists(logf))

# ---- Print -------------------------------------------------------------------------------------
options(width = 200)
cat(sprintf("\nSignificance at p < %g (uncorrected), training vs holdout, by variable:\n", alpha))
print(table(cmp$group, factor(cmp$significance, c("both", "training only", "holdout only", "neither", "not estimable in both"))))
nj <- both & cmp$group != "judge_group" & cmp$group != "(Intercept)"
cat(sprintf("\nEstimable in both: %d terms. Same sign: %.1f%% (%.1f%% excluding judges).\n",
            sum(both), 100 * mean(cmp$sign_agrees[both]), 100 * mean(cmp$sign_agrees[nj])))
cat(sprintf("Training estimate inside the holdout 95%% CI: %.1f%% (%.1f%% excluding judges).\n",
            100 * mean(cmp$train_estimate_in_holdout_ci[both]), 100 * mean(cmp$train_estimate_in_holdout_ci[nj])))
cat(sprintf("Correlation of training and holdout coefficients, excluding judges: %.3f\n",
            cor(cmp$coef_train[nj], cmp$coef_holdout[nj])))
cat(sprintf("Terms with fewer than %d holdout cases: %d\n", few_cases, sum(cmp$few_holdout_cases, na.rm = TRUE)))
cat("\nSaved", file.path(out_dir, c("ols_run4_holdout_coefficients.csv", "ols_run4_train_vs_holdout.csv")), "\nLogged in", logf, "\n")
