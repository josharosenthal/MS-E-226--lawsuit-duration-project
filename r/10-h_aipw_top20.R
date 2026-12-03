# =============================================================================
# 10-h_aipw_top20.R — Part 2, 4(b)-(d): doubly robust (AIPW) estimate of the effect on duration of
# a TOP-20 (BCG headcount) defense firm, against defense counsel from a firm not on the BCG list
# (Josh, 2 Dec 2026; change 122). TRAINING CASES ONLY; the holdout is not read.
#
# Cases: training cases that ended in court (as in 10-a), whose first defendant's lead attorney is
#   treated  T = 1   defendant_firm_rank "rank 1-20"
#   control  T = 0   defendant_firm_rank "not in list" (counsel appeared, firm not on the BCG list)
#   Left out: "no counsel listed" (the defendant's lawyer never appeared - often a default or an
#   early dismissal, which is partly an outcome), ranks 21-200, headcount not given, no defendant.
# Outcome: log(1 + duration in days), as in 10-a.
# Covariates: only those fixed at filing - counts (log 1 + n_parties, n_plaintiffs, n_defendants),
#   year_dir, filing_month, filing_weekday, court, nature_suit, cause_group, jurisdiction,
#   arrival_route, class_action_alleged, in_forma_pauperis, diversity_residence, county_area_class,
#   first_plaintiff_type, first_defendant_type, plaintiff_firm_cases, plaintiff_org_attorney,
#   and the JUDGE: judge_group and judge_type, with 10-a's run 4 recode.
#   Not used, because they can happen after the defense firm is hired (so may be caused by it):
#   jury_demand (a defendant's demand comes with the answer), has_related_case, consolidation_role,
#   tro_pi_motion_60d, amicus, any_referral; and defendant_pro_se (overlaps the treatment).
# Method: cross-fitting with 5 folds of consolidation groups. In each fold, on the other 4 folds:
#   e(x)  = P(T = 1 | x)          penalized logistic (glmnet, lasso by default) or XGBoost
#   m1(x) = E(Y | T = 1, x), m0(x) = E(Y | T = 0, x)   penalized linear (glmnet) or XGBoost
#   then predictions for the held-out fold. e is clipped to [0.01, 0.99] (counts reported).
#   ATE  = mean of  m1 - m0 + T (Y - m1) / e - (1 - T) (Y - m0) / (1 - e)
#   ATT  = mean over treated of the effect: sum[ T (Y - m0) - (1 - T) e/(1 - e) (Y - m0) ] / n_treated
#   SEs from each case's influence value: plain, clustered by court (t on courts - 1 df), and by
#   consolidation group. Also: the ATE on the overlap region 0.05 <= e <= 0.95, and for comparison
#   the raw difference in means, the IPW-only (Hajek) ATT, and OLS of Y on T and the same
#   covariates (court-clustered SE) on the same cases.
# Balance: standardized mean difference of every covariate column, raw and with the ATT weights
#   (controls weighted e/(1 - e)); the 20 largest raw ones are printed (judge columns anonymized).
# Outputs (models/reg/ and plots/; codes, counts and estimates only):
#   aipw_top20_<learner>_summary.csv   estimates, SEs, 95% CIs, p-values, % change in duration
#   aipw_top20_<learner>_balance.csv   SMDs raw and weighted, every column
#   aipw_top20_<learner>_overlap.csv   propensity quantiles by group, counts clipped
#   plots/aipw_top20_<learner>_propensity.png
#   aipw_top20_<learner>.rds           T, Y, e, m0, m1, fold, influence values, court (no ucid)
# Run:  Rscript ~/scales_setup/r/10-h_aipw_top20.R [glmnet|xgb]       (default glmnet)
# Batch job: 4 CPUs, 32G, ~1-3 h for glmnet:
#   sbatch -c 4 --mem=32G -t 6:00:00 -o ~/reg_logs/10h_%j.log --wrap="bash -lc 'module load r; Rscript ~/scales_setup/r/10-h_aipw_top20.R glmnet'"
# =============================================================================

r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))
source(file.path(r_dir, "00_sample.R"))
if (!file.exists(split_file)) stop("No holdout split yet - run 03_holdout.R first.")
suppressPackageStartupMessages(library(Matrix))
learner <- if (length(commandArgs(TRUE))) commandArgs(TRUE)[1] else "glmnet"
if (!learner %in% c("glmnet", "xgb")) stop("Learner must be glmnet or xgb.")
alpha_net <- as.numeric(Sys.getenv("AIPW_ALPHA", "1"))           # glmnet: 1 = lasso, 0 = ridge
n_folds <- 5; clip <- 0.01; seed <- 226
n_threads <- as.integer(Sys.getenv("SLURM_CPUS_PER_TASK", "1"))
out_dir <- file.path(project_dir, "models", "reg"); plot_dir <- file.path(project_dir, "plots")
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE); dir.create(plot_dir, showWarnings = FALSE)
tag <- paste0("aipw_top20_", learner)
options(width = 200)

# ---- Data -------------------------------------------------------------------------------------
counts <- c("n_parties", "n_plaintiffs", "n_defendants")
categories <- c("year_dir", "filing_month", "filing_weekday", "court", "nature_suit", "cause_group", "jurisdiction",
                "arrival_route", "class_action_alleged", "in_forma_pauperis", "diversity_residence", "county_area_class",
                "first_plaintiff_type", "first_defendant_type", "plaintiff_firm_cases", "plaintiff_org_attorney",
                "judge_group", "judge_type")
d <- dbGetQuery(con, sprintf("
  WITH k AS (
    SELECT *,
      regexp_extract(CAST(case_id AS VARCHAR), '([0-9]{2})-[a-z]{2}-', 1) || '-' ||
        ltrim(regexp_extract(CAST(case_id AS VARCHAR), '-[a-z]{2}-([0-9]+)', 1), '0') AS own_key,
      CASE WHEN nullif(trim(CAST(lead_case_id AS VARCHAR)), '') IS NOT NULL
           THEN regexp_extract(CAST(lead_case_id AS VARCHAR), '([0-9]{2})-[a-z]{2}-', 1) || '-' ||
                ltrim(regexp_extract(CAST(lead_case_id AS VARCHAR), '-[a-z]{2}-([0-9]+)', 1), '0') END AS lead_key
    FROM train_fjc
    WHERE duration_capped_days IS NOT NULL AND event_observed
      AND defendant_firm_rank IN ('rank 1-20', 'not in list'))
  SELECT ucid, %s, defendant_firm_rank, duration_capped_days,
    md5(CASE WHEN lead_key IS NOT NULL AND lead_key <> '-' THEN court || '|' || lead_key
             WHEN coalesce(consolidation_role = 'lead', false) AND own_key <> '-' THEN court || '|' || own_key
             ELSE ucid END) AS cons_group
  FROM k ORDER BY ucid", paste(c(counts, categories), collapse = ", ")))
for (v in categories) d[[v]] <- ifelse(is.na(d[[v]]), "(NA)", as.character(d[[v]]))
for (v in counts) d[[v]][is.na(d[[v]])] <- 0
# 10-a's run 4 judge recode (change 100)
other <- "other (fewer than 20 training cases)"
d$judge_group[d$judge_group %in% c("unassigned", "(no judge listed)") | d$judge_type == "appointed after filing"] <- other
d$judge_type[d$judge_type %in% c("unassigned", "no judge listed", "appointed after filing", "not matched")] <- "unknown"
tr <- as.numeric(d$defendant_firm_rank == "rank 1-20"); y <- log1p(d$duration_capped_days); n <- nrow(d)
cat(sprintf("%s cases that ended in court: %s with a top-20 defense firm, %s with a firm not on the BCG list.\n",
            format(n, big.mark = ","), format(sum(tr), big.mark = ","), format(sum(1 - tr), big.mark = ",")))

# Design: one dummy per non-reference level (reference = most common), log counts. No interactions:
# XGBoost finds them; the lasso is additive.
most_common <- function(f) names(which.max(table(f)))
df <- data.frame(lapply(setNames(categories, categories), function(v) { f <- factor(d[[v]]); relevel(f, most_common(f)) }), check.names = FALSE)
df <- df[, vapply(df, nlevels, 0L) >= 2, drop = FALSE]
for (v in counts) df[[v]] <- log1p(d[[v]])
M <- sparse.model.matrix(~ ., df)
cgrp <- names(df)[attr(M, "assign")[-1]]                         # each column's variable
X <- M[, -1, drop = FALSE]; rm(M)
nz <- colSums(X != 0) > 0; X <- X[, nz, drop = FALSE]; cgrp <- cgrp[nz]
anon <- function(j) ifelse(cgrp[j] == "judge_group", paste0("judge_group[col ", j, "]"), colnames(X)[j])
cat(sprintf("Design: %d columns (%d judge columns).\n", ncol(X), sum(cgrp == "judge_group")))

# Folds of consolidation groups (a lead case and its members stay together)
set.seed(seed)
gid <- as.integer(factor(d$cons_group))
fold <- sample(rep_len(1:n_folds, max(gid)))[gid]
inner <- sample(rep_len(1:3, max(gid)))[gid]                    # glmnet's own cross-validation folds

# ---- Learners ---------------------------------------------------------------------------------
fit_predict <- function(idx_fit, idx_pred, yy, family) {
  if (learner == "glmnet") {
    if (n_threads > 1) doParallel::registerDoParallel(cores = min(3, n_threads))
    cv <- glmnet::cv.glmnet(X[idx_fit, , drop = FALSE], yy[idx_fit], family = family, alpha = alpha_net,
                            foldid = as.integer(factor(inner[idx_fit])), standardize = FALSE, parallel = n_threads > 1)
    if (n_threads > 1) doParallel::stopImplicitCluster()
    as.vector(predict(cv, X[idx_pred, , drop = FALSE], s = "lambda.min", type = "response"))
  } else {
    p <- list(eta = 0.1, max_depth = 6, subsample = 0.8, colsample_bytree = 0.8, min_child_weight = 5,
              objective = if (family == "binomial") "binary:logistic" else "reg:squarederror", nthread = n_threads, seed = seed)
    b <- xgboost::xgb.train(params = p, data = xgboost::xgb.DMatrix(X[idx_fit, , drop = FALSE], label = yy[idx_fit]), nrounds = 300, verbose = 0)
    predict(b, xgboost::xgb.DMatrix(X[idx_pred, , drop = FALSE]))
  }
}
e <- m0 <- m1 <- rep(NA_real_, n)
for (k in 1:n_folds) {
  t0 <- Sys.time(); te <- which(fold == k); fi <- which(fold != k)
  e[te]  <- fit_predict(fi, te, tr, "binomial")
  m1[te] <- fit_predict(fi[tr[fi] == 1], te, y, "gaussian")
  m0[te] <- fit_predict(fi[tr[fi] == 0], te, y, "gaussian")
  cat(sprintf("fold %d: %s cases predicted (%.1f min)\n", k, format(length(te), big.mark = ","), as.numeric(difftime(Sys.time(), t0, units = "mins"))))
}
n_low <- sum(e < clip); n_high <- sum(e > 1 - clip)
ec <- pmin(pmax(e, clip), 1 - clip)

# ---- Estimates --------------------------------------------------------------------------------
G_court <- length(unique(d$court))
se_of <- function(phi, est, idx = seq_len(n)) {                  # phi: influence values, mean = est
  u <- phi[idx] - est; m <- length(idx)
  cl <- function(g) { s <- tapply(u, g[idx], sum); G <- length(s); sqrt(G / (G - 1) * sum(s^2)) / m }
  c(iid = sd(phi[idx]) / sqrt(m), court = cl(d$court), group = cl(d$cons_group))
}
row <- function(estimator, estimand, est, se, n_cases) {
  data.frame(estimator = estimator, estimand = estimand, n_cases = n_cases, estimate = est,
             se_iid = se[["iid"]], se_court = se[["court"]], se_group = se[["group"]],
             ci_low = est - qt(0.975, G_court - 1) * se[["court"]], ci_high = est + qt(0.975, G_court - 1) * se[["court"]],
             p_value_court = 2 * pt(-abs(est / se[["court"]]), G_court - 1),
             pct_change_duration = 100 * (exp(est) - 1))
}
phi_ate <- m1 - m0 + tr * (y - m1) / ec - (1 - tr) * (y - m0) / (1 - ec)
ate <- mean(phi_ate)
p1 <- mean(tr); w0 <- ec / (1 - ec)
att <- sum(tr * (y - m0) - (1 - tr) * w0 * (y - m0)) / sum(tr)
phi_att <- (tr * (y - m0) - (1 - tr) * w0 * (y - m0) - tr * att) / p1 + att   # mean = att
ov <- which(e >= 0.05 & e <= 0.95)
ate_ov <- mean(phi_ate[ov])
naive <- mean(y[tr == 1]) - mean(y[tr == 0])
phi_naive <- tr * (y - mean(y[tr == 1])) / p1 - (1 - tr) * (y - mean(y[tr == 0])) / (1 - p1) + naive
hajek <- mean(y[tr == 1]) - sum(w0 * (1 - tr) * y) / sum(w0 * (1 - tr))
phi_hajek <- (tr * (y - mean(y[tr == 1])) - (1 - tr) * w0 * (y - sum(w0 * (1 - tr) * y) / sum(w0 * (1 - tr)))) / p1 + hajek
# OLS of y on T and the same covariates, court-clustered SE (sandwich written out, HC1 factor)
Z <- cbind(1, tr, X); ZtZ <- as.matrix(crossprod(Z)); q <- qr(ZtZ, tol = 1e-9)
bz <- qr.coef(q, as.vector(crossprod(Z, y))); bz[is.na(bz)] <- 0
keep <- q$pivot[seq_len(q$rank)]; keep <- sort(keep)
rz <- y - as.vector(Z %*% bz)
wrow <- solve(ZtZ[keep, keep])[match(2, keep), ]
h <- as.vector(Z[, keep, drop = FALSE] %*% wrow) * rz
ols_se <- function(g) { s <- tapply(h, g, sum); G <- length(s); sqrt(G / (G - 1) * (n - 1) / (n - length(keep)) * sum(s^2)) }
ols_row <- data.frame(estimator = "OLS, same covariates", estimand = "coefficient on T", n_cases = n, estimate = bz[2],
                      se_iid = sqrt(sum(h^2)), se_court = ols_se(d$court), se_group = ols_se(d$cons_group))
ols_row$ci_low <- ols_row$estimate - qt(0.975, G_court - 1) * ols_row$se_court
ols_row$ci_high <- ols_row$estimate + qt(0.975, G_court - 1) * ols_row$se_court
ols_row$p_value_court <- 2 * pt(-abs(ols_row$estimate / ols_row$se_court), G_court - 1)
ols_row$pct_change_duration <- 100 * (exp(ols_row$estimate) - 1)

summ <- rbind(row(paste("AIPW", learner), "ATT (cases with a top-20 firm)", att, se_of(phi_att, att), n),
              row(paste("AIPW", learner), "ATE (all cases in the sample)", ate, se_of(phi_ate, ate), n),
              row(paste("AIPW", learner), "ATE, overlap region 0.05 <= e <= 0.95", ate_ov, se_of(phi_ate, ate_ov, ov), length(ov)),
              row(paste("IPW (Hajek)", learner), "ATT", hajek, se_of(phi_hajek, hajek), n),
              row("raw difference in means", "none (no adjustment)", naive, se_of(phi_naive, naive), n),
              ols_row)
summ$learner <- learner; summ$propensity_clipped <- sprintf("%d below %.2f, %d above %.2f", n_low, clip, n_high, 1 - clip)
rownames(summ) <- NULL
write.csv(summ, file.path(out_dir, paste0(tag, "_summary.csv")), row.names = FALSE)
cat("\nEstimates (log duration; pct_change = 100 (exp(estimate) - 1); CIs and p from court-clustered SEs, t on", G_court - 1, "df)\n")
print(summ[, c("estimator", "estimand", "n_cases", "estimate", "se_iid", "se_court", "se_group", "ci_low", "ci_high", "p_value_court", "pct_change_duration")], digits = 3, row.names = FALSE)

# ---- Overlap and balance ----------------------------------------------------------------------
qs <- c(0, 0.01, 0.05, 0.1, 0.25, 0.5, 0.75, 0.9, 0.95, 0.99, 1)
ovl <- data.frame(quantile = qs, treated = quantile(e[tr == 1], qs), control = quantile(e[tr == 0], qs))
write.csv(ovl, file.path(out_dir, paste0(tag, "_overlap.csv")), row.names = FALSE)
cat(sprintf("\nPropensity (cross-fitted): clipped %d below %.2f and %d above %.2f; %s of %s cases in the overlap region [0.05, 0.95]\n",
            n_low, clip, n_high, 1 - clip, format(length(ov), big.mark = ","), format(n, big.mark = ",")))
cat(sprintf("Treated cases with e < 0.05: %d of %d. Controls with e > 0.95: %d.\n", sum(tr == 1 & e < 0.05), sum(tr), sum(tr == 0 & e > 0.95)))
print(ovl, digits = 3, row.names = FALSE)
png(file.path(plot_dir, paste0(tag, "_propensity.png")), width = 900, height = 550)
br <- seq(0, 1, by = 0.02)
h0 <- hist(e[tr == 0], breaks = br, plot = FALSE); h1 <- hist(e[tr == 1], breaks = br, plot = FALSE)
plot(h0$mids, h0$density, type = "s", lwd = 2, col = "grey40", log = "", xlab = "Cross-fitted propensity P(top-20 firm | filing covariates, judge)",
     ylab = "Density", ylim = c(0, max(h0$density, h1$density)), main = "Overlap: top-20 defense firm vs non-BCG firm")
lines(h1$mids, h1$density, type = "s", lwd = 2, col = "firebrick")
legend("topright", c(sprintf("non-BCG firm (n = %s)", format(sum(1 - tr), big.mark = ",")), sprintf("top-20 firm (n = %s)", format(sum(tr), big.mark = ","))),
       col = c("grey40", "firebrick"), lwd = 2, bty = "n")
invisible(dev.off())
smd <- function(w) {                                             # weighted SMD, every column, pooled raw SD
  m1c <- as.vector(crossprod(X, tr)) / sum(tr)
  m0c <- as.vector(crossprod(X, w * (1 - tr))) / sum(w * (1 - tr))
  v1 <- as.vector(crossprod(X^2, tr)) / sum(tr) - (as.vector(crossprod(X, tr)) / sum(tr))^2
  v0 <- as.vector(crossprod(X^2, 1 - tr)) / sum(1 - tr) - (as.vector(crossprod(X, 1 - tr)) / sum(1 - tr))^2
  (m1c - m0c) / sqrt(pmax((v1 + v0) / 2, 1e-12))
}
bal <- data.frame(term = anon(seq_len(ncol(X))), group = cgrp, smd_raw = smd(rep(1, n)), smd_att_weighted = smd(w0))
bal <- bal[order(-abs(bal$smd_raw)), ]; rownames(bal) <- NULL
write.csv(bal, file.path(out_dir, paste0(tag, "_balance.csv")), row.names = FALSE)
cat(sprintf("\nBalance: largest |SMD| raw %.3f, after ATT weighting %.3f; columns with |SMD| > 0.1: %d raw, %d weighted.\n",
            max(abs(bal$smd_raw)), max(abs(bal$smd_att_weighted)), sum(abs(bal$smd_raw) > 0.1), sum(abs(bal$smd_att_weighted) > 0.1)))
print(head(bal, 20), digits = 3, row.names = FALSE)

saveRDS(list(learner = learner, alpha = alpha_net, T = tr, Y = y, e = e, m0 = m0, m1 = m1, fold = fold, court = d$court,
             phi_ate = phi_ate, phi_att = phi_att, summary = summ, overlap = ovl, balance = bal),
        file.path(out_dir, paste0(tag, ".rds")))
cat("\nSaved", file.path(out_dir, paste0(tag, "_summary.csv")), "and the balance, overlap, plot and .rds files.\n")
