# =============================================================================
# 10-a_ols_full_run4.R — OLS of log(1 + duration) on ALL TRAINING CASES, run 4 variables, for
# inference (Josh, 22 Nov 2026; change 109). Every step in one file, with the choices fixed.
# TRAINING CASES ONLY; the holdout is not read.
#
# This is the same fit as `Rscript 08-a_ols.R 4 full` (reg_helpers.R's run_reg_job), written out
# without the options the 08 scripts need for other models, runs and folds (penalties, the 10/10
# rule, fold jobs, model_spec.csv lookups). It gives the same coefficients and standard errors
# (checked on synthetic data). The one thing it still sources is 00_sample.R, which defines the
# cases and builds every variable from the raw files (shared by every script, too long to repeat).
#
#   Rscript ~/scales_setup/r/10-a_ols_full_run4.R
# Output: ~/scales_project/models/reg/ols_run4_full_standalone_coefficients.csv
#   (a new file: 08-a's ols_run4_foldfull_coefficients.csv is left as it is)
# Batch job: --cpus-per-task=1 --mem=64G (lm() and sandwich need X as a dense matrix, ~5 GB per copy).
# Standard errors from sandwich::vcovCL (checked against the formula written out in step 9).
# =============================================================================

library(DBI)
library(Matrix)
r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))

# ---- Step 1. The cases ---------------------------------------------------------------
# 00_sample.R opens the database and defines train_fjc: the training cases of the chosen
# population, after the exclusions and missing-data drops, with every covariate built. The
# training-dependent labels (judges with fewer than 20 training cases -> "other", causes with
# fewer than 100 -> "title:other", the cause fill) are already computed from training cases.
source(file.path(r_dir, "00_sample.R"))
if (!file.exists(split_file)) stop("No holdout split yet - run 03_holdout.R first.")

# ---- Step 2. The variables (run 4 for the duration models; DATA_DICTIONARY.md 1A and 1B) -----
counts <- c("n_parties", "n_plaintiffs", "n_defendants")              # entered as log(1 + count)
categories <- c("year_dir", "filing_month", "filing_weekday", "case_number_parity",
                "court", "nature_suit", "cause_group", "jurisdiction", "jury_demand", "arrival_route",
                "class_action_alleged", "in_forma_pauperis", "diversity_residence", "county_area_class",
                "first_plaintiff_type", "first_defendant_type",
                "plaintiff_firm_cases", "defendant_firm_appeared", "defendant_pro_se", "plaintiff_org_attorney",
                "has_related_case", "consolidation_role", "tro_pi_motion_60d", "amicus",
                "judge_group", "judge_type", "any_referral")                # the last three: added in run 4
interactions <- list(c("nature_suit", "plaintiff_firm_cases"),       # category x category
                     c("nature_suit", "jurisdiction"),               # category x category
                     c("n_parties", "n_defendants"))                 # count x count
stopifnot(length(counts) + length(categories) == 30)

# ---- Step 3. Read the training cases ---------------------------------------------------
# Sorted by ucid so the rows (and so any tie-breaks below) are the same every run.
# cons_group: a code for the case's consolidation group (court + the lead case's number), used
# only for the second set of clustered standard errors. A lead case uses its own number; any
# other case is its own group.
d <- dbGetQuery(con, sprintf("
  WITH k AS (
    SELECT *,
      regexp_extract(CAST(case_id AS VARCHAR), '([0-9]{2})-[a-z]{2}-', 1) || '-' ||
        ltrim(regexp_extract(CAST(case_id AS VARCHAR), '-[a-z]{2}-([0-9]+)', 1), '0') AS own_key,
      CASE WHEN nullif(trim(CAST(lead_case_id AS VARCHAR)), '') IS NOT NULL
           THEN regexp_extract(CAST(lead_case_id AS VARCHAR), '([0-9]{2})-[a-z]{2}-', 1) || '-' ||
                ltrim(regexp_extract(CAST(lead_case_id AS VARCHAR), '-[a-z]{2}-([0-9]+)', 1), '0') END AS lead_key
    FROM train_fjc
    WHERE duration_capped_days IS NOT NULL AND event_observed IS NOT NULL)
  SELECT ucid, %s, duration_capped_days, event_observed,
    md5(CASE WHEN lead_key IS NOT NULL AND lead_key <> '-' THEN court || '|' || lead_key
             WHEN coalesce(consolidation_role = 'lead', false) AND own_key <> '-' THEN court || '|' || own_key
             ELSE ucid END) AS cons_group
  FROM k ORDER BY ucid", paste(c(counts, categories), collapse = ", ")))

# Missing values: a missing category becomes its own level "(NA)"; a missing count becomes 0.
for (v in categories) d[[v]] <- factor(ifelse(is.na(d[[v]]), "(NA)", as.character(d[[v]])))
for (v in counts) d[[v]][is.na(d[[v]])] <- 0

# ---- Step 4. The outcome -----------------------------------------------------------------
# Cases that ended in court (a case transferred out has no duration in this court).
d <- d[d$event_observed, ]
y <- log1p(d$duration_capped_days)

# ---- Step 5. The run 4 recode of the judge variables (change 100) --------------------------
# The judge recorded at collection can show what happened after filing. Cases with no judge yet
# ("unassigned", "(no judge listed)") or a judge "appointed after filing" join the cross-court
# level "other (fewer than 20 training cases)"; in judge_type those labels and "not matched"
# become "unknown". Named judges keep their own levels.
jg <- as.character(d$judge_group); jt <- as.character(d$judge_type)
other <- "other (fewer than 20 training cases)"
jg[jg %in% c("unassigned", "(no judge listed)") | jt == "appointed after filing"] <- other
jt[jt %in% c("unassigned", "no judge listed", "appointed after filing", "not matched")] <- "unknown"
d$judge_group <- factor(jg); d$judge_type <- factor(jt)
cat(sprintf("%s training cases that ended in court.\n", format(nrow(d), big.mark = ",")))

# ---- Step 6. Main effects -----------------------------------------------------------------
# Counts: log(1 + count). Categories: each level measured against the variable's MOST COMMON
# level (the reference, left out). A variable with one level only is left out.
most_common <- function(f) names(which.max(table(f)))
logc <- lapply(setNames(counts, counts), function(v) log1p(d[[v]]))
fac <- list()
for (v in categories) {
  f <- droplevels(d[[v]])
  if (nlevels(f) < 2) { cat(v, "has one level only - left out\n"); next }
  fac[[v]] <- relevel(f, most_common(f))
}

# judge_group: judges are nested in courts, and court is in the model, so some judge columns are
# exactly redundant. Which ones are left out:
#   - in a court whose cases all have a named judge of that court, its judges add up to the court
#     dummy: that court's BUSIEST judge is left out (the court's reference judge);
#   - the levels that span courts (here "other (fewer than 20 training cases)") add up, with the
#     rest, to the intercept: the most common cross-court level is left out.
# So each judge coefficient is a DIFFERENCE between judges of the same court (in a court that
# also has "other" cases, measured against that court's "other" cases).
ct <- as.character(d$court); jgf <- fac$judge_group
n_courts_per_level <- tapply(ct, jgf, function(z) length(unique(z)))
nested <- names(n_courts_per_level)[!is.na(n_courts_per_level) & n_courts_per_level == 1]
cross  <- setdiff(names(n_courts_per_level)[!is.na(n_courts_per_level)], nested)
only_nested <- tapply(jgf %in% nested, ct, all)
in_full_courts <- jgf %in% nested & ct %in% names(only_nested)[only_nested]
judge_drop <- character(0)
if (any(in_full_courts)) {
  tab <- table(droplevels(jgf[in_full_courts]), ct[in_full_courts])
  judge_drop <- rownames(tab)[apply(tab, 2, which.max)[colSums(tab) > 0]]
}
n_ref_courts <- length(judge_drop)
if (length(cross)) judge_drop <- c(judge_drop, most_common(droplevels(jgf[jgf %in% cross])))
cat(sprintf("judge_group: busiest judge left out in %d court(s); cross-court reference \"%s\"\n",
            n_ref_courts, if (length(cross)) tail(judge_drop, 1) else "none"))

# The design matrix: intercept, a dummy per non-reference level, the logged counts. judge_group
# gets a dummy for every level, then the redundant judge columns chosen above are removed.
df <- data.frame(fac, check.names = FALSE)
for (v in counts) df[[v]] <- logc[[v]]
ctr <- lapply(names(fac), function(v) if (v == "judge_group" && length(judge_drop)) contrasts(fac[[v]], contrasts = FALSE) else "contr.treatment")
names(ctr) <- names(fac)
X <- sparse.model.matrix(reformulate(names(df)), df, contrasts.arg = ctr)
grp <- c("(Intercept)", names(df)[attr(X, "assign")[attr(X, "assign") > 0]])   # each column's variable
drop <- which(grp == "judge_group" & colnames(X) %in% paste0("judge_group", judge_drop))
if (length(drop)) { X <- X[, -drop, drop = FALSE]; grp <- grp[-drop] }

# ---- Step 7. Interactions ------------------------------------------------------------------
# category x category: one column per combination of levels seen in the data, except
#   combinations that involve either variable's reference level (the main effects cover those).
# count x count: the product of the two logged counts, each centred at its mean.
for (pr in interactions) {
  a <- pr[1]; b <- pr[2]; label <- paste(a, "x", b)
  if (all(pr %in% counts)) {
    z <- (logc[[a]] - mean(logc[[a]])) * (logc[[b]] - mean(logc[[b]]))
    Z <- Matrix(z, ncol = 1, sparse = TRUE, dimnames = list(NULL, label))
  } else {
    fa <- fac[[a]]; fb <- fac[[b]]; cell <- paste(fa, fb, sep = "\r")
    cand <- unique(cell)
    cand <- cand[!(sub("\r.*", "", cand) == levels(fa)[1] | sub(".*\r", "", cand) == levels(fb)[1])]
    j <- match(cell, cand); i <- which(!is.na(j))
    Z <- sparseMatrix(i = i, j = j[i], x = 1, dims = c(length(cell), length(cand)),
                      dimnames = list(NULL, paste0(label, ": ", sub("\r", " | ", cand))))
  }
  cat(sprintf("%s: %d column(s)\n", label, ncol(Z)))
  X <- cbind(X, Z); grp <- c(grp, rep(label, ncol(Z)))
}
X <- as(X, "CsparseMatrix")
keep_cols <- which(colSums(X != 0) > 0)                     # drop any all-zero column
X <- X[, keep_cols, drop = FALSE]; grp <- grp[keep_cols]
cat(sprintf("Design: %s cases x %d columns.\n", format(nrow(X), big.mark = ","), ncol(X)))

# ---- Step 8. Fit OLS ------------------------------------------------------------------------
# Solve the normal equations (X'X) b = X'y with a pivoted QR. Columns that are exact linear
# combinations of others ("aliased") get a coefficient of 0 and no standard error.
XtX <- as.matrix(crossprod(X))
q <- qr(XtX, tol = 1e-9)
b <- qr.coef(q, as.vector(crossprod(X, y))); b[is.na(b)] <- 0
aliased <- setdiff(seq_len(ncol(X)), q$pivot[seq_len(q$rank)])
fitted <- as.vector(X %*% b); resid <- y - fitted
cat(sprintf("In-sample R-squared %.4f; %d aliased column(s).\n", 1 - sum(resid^2) / sum((y - mean(y))^2), length(aliased)))

# ---- Step 9. Clustered standard errors ---------------------------------------------------------
# Sandwich variance: V = B (sum over clusters of u_g u_g') B, with B = (X'X)^-1 and u_g = X_g' e_g
# (each cluster's residuals times its rows of X), times the usual small-sample factor
# G/(G-1) * (n-1)/(n-p). Errors may be correlated in any way within a cluster; clusters are
# treated as independent.
cluster_se <- function(cluster) {
  keep <- setdiff(seq_len(ncol(X)), aliased)
  Bi <- solve(XtX[keep, keep, drop = FALSE])
  G <- sparseMatrix(i = seq_along(cluster), j = as.integer(factor(cluster)), x = 1)
  U <- as.matrix(crossprod(G, Diagonal(x = resid) %*% X[, keep, drop = FALSE]))   # one row per cluster
  n <- nrow(X); p <- length(keep); g <- ncol(G)
  V <- (g / (g - 1)) * ((n - 1) / (n - p)) * Bi %*% crossprod(U) %*% Bi
  se <- rep(NA_real_, ncol(X)); se[keep] <- sqrt(pmax(diag(V), 0)); se
}
# (a) by COURT: allows correlation among all cases in a court (including among one judge's cases,
#     since judges sit within courts). 94 courts. A column that is non-zero in only one court (each
#     court dummy, each judge dummy, an interaction cell seen in one court) has no variation across
#     courts to measure, so its court-clustered SE isn't usable (se_usable = FALSE).
# (b) by CONSOLIDATION GROUP: correlation only among a lead case and its members; most groups are a
#     single case, so this is close to an ordinary heteroskedasticity-robust SE.
# se_reported: (a) where usable, otherwise (b).
se_court_hand <- cluster_se(d$court)
se_group_hand <- cluster_se(d$cons_group)

# The same standard errors from the sandwich package (Part 2 requires sandwich): refit with lm()
# on the non-aliased columns (the intercept is already a column of X, hence "- 1"), then
# vcovCL() with type = "HC1", whose default adjustment is the same G/(G-1) * (n-1)/(n-p) as above.
# lm() needs X as an ordinary (dense) matrix: about 5 GB on the real data, hence the job's memory.
# The reported SEs are sandwich's; the hand-written ones are a check, and the script stops if
# the coefficients or SEs disagree.
library(sandwich)
ka <- setdiff(seq_len(ncol(X)), aliased)
Xd <- as.matrix(X[, ka, drop = FALSE])
fit_lm <- lm(y ~ Xd - 1)
if (max(abs(coef(fit_lm) - b[ka])) > 1e-6) stop("lm() and the QR fit give different coefficients.")
rm(Xd); gc(verbose = FALSE)
sw_se <- function(cluster) { se <- rep(NA_real_, ncol(X)); se[ka] <- sqrt(pmax(diag(vcovCL(fit_lm, cluster = cluster, type = "HC1")), 0)); se }
se_court <- sw_se(d$court)
se_group <- sw_se(d$cons_group)
rel_gap <- function(a, b) max(abs(a - b) / pmax(abs(b), 1e-12), na.rm = TRUE)
gap <- c(court = rel_gap(se_court_hand, se_court), group = rel_gap(se_group_hand, se_group))
cat(sprintf("sandwich::vcovCL vs the hand-written sandwich: largest relative difference %.2g (court), %.2g (group)\n",
            gap[["court"]], gap[["group"]]))
if (any(gap > 1e-6)) stop("The sandwich package and the hand-written formula disagree - stopping.")
rm(fit_lm); gc(verbose = FALSE)
court_id <- as.integer(factor(d$court))
n_courts <- vapply(seq_len(ncol(X)), function(j) {
  rows <- X@i[seq.int(X@p[j] + 1L, length.out = X@p[j + 1L] - X@p[j])] + 1L
  length(unique(court_id[rows])) }, 1L)

# ---- Step 10. The coefficients table ---------------------------------------------------------
co <- data.frame(term = colnames(X), group = grp, coefficient = b,
                 se_cluster_court = se_court, n_courts = n_courts, se_usable = n_courts >= 2,
                 se_cluster_group = se_group)
co$se_reported <- ifelse(co$se_usable, co$se_cluster_court, co$se_cluster_group)
co$se_type <- ifelse(co$se_usable, "court", "consolidation group")
co$aliased <- seq_len(ncol(X)) %in% aliased
# p-values: for court-clustered SEs a t distribution with (number of courts - 1) degrees of
# freedom, the usual choice with a modest number of clusters; for group-clustered SEs (thousands
# of groups) the normal. Two-sided. With ~2,400 coefficients, about 1 in 20 true zeros will show
# p < 0.05 by chance.
co$t_value <- co$coefficient / co$se_reported
co$p_value <- ifelse(co$se_usable, 2 * pt(-abs(co$t_value), df = length(unique(d$court)) - 1), 2 * pnorm(-abs(co$t_value)))
out <- file.path(project_dir, "models", "reg", "ols_run4_full_standalone_coefficients.csv")
dir.create(dirname(out), showWarnings = FALSE, recursive = TRUE)
write.csv(co, out, row.names = FALSE)
cat(sprintf("%d coefficients (%d with court-clustered SEs, %d with group-clustered). Saved %s\n",
            nrow(co), sum(co$se_usable), sum(!co$se_usable), out))
# Coefficients are on log(1 + days): exp(coefficient) - 1 is roughly the proportional change in
# (1 + days) for that level against the reference, holding the other variables fixed.
