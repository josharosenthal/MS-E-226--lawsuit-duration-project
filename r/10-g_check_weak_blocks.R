# =============================================================================
# 10-g_check_weak_blocks.R — why two blocks' bootstrap SEs don't match their sandwich SEs
# (Josh, 2 Dec 2026; change 121). TRAINING CASES ONLY; the holdout is not read.
#
# Refits 10-a's OLS in memory (10-a's steps 1-8; nothing of 10-a's is rewritten) and checks:
#
# (1) diversity_residence and jurisdictionDiversity: all ~34 coefficients have the same sandwich SE
#     (~1.08) and are missing in the same ~5% of bootstrap resamples. Suspected cause: the sum of
#     the diversity_residence dummies is almost the jurisdiction = Diversity dummy, apart from a
#     few cases. Checks:
#       a. jurisdiction x residence class (not diversity / a residence pair / not recorded / no FJC)
#       b. the design's weakest directions: the smallest eigenvalues of X'X (columns scaled to
#          length 1) and the columns that load on each
#       c. the cases that identify the weakest direction (where X v is not ~0): how many, in how
#          many consolidation groups and courts, and their jurisdiction / residence values
#       d. P(a bootstrap resample draws none of those groups) ~ exp(-groups), vs the ~5% seen
# (2) defendant_firm_appeared "rank 161-180": bootstrap SE ~0.107 vs group-clustered SE ~0.039.
#     Suspected cause: a few clusters with large same-sign residuals. For it (and, to compare,
#     "rank 141-160" and jurisdictionDiversity):
#       a. each consolidation group's influence on the coefficient, IF_g = [(X'X)^-1 X_g' e_g]_j
#          (the sandwich variance is sum IF_g^2): share of that sum from the top 1/5/10/50 groups,
#          and the top groups' size, court and how many of their cases are in the level
#       b. the same summed by court (what the court-clustered SE sees)
#       c. the coefficient refitted without the top 1, 5, 10 influential groups (exact refit)
#       d. the level's cases by court, and the share in each court's top judge (judge anonymized)
#       e. which of the 20 BCG "161-180" firms appear among the level's cases' counsel (from
#          counsel.parquet office names cleaned as in 01_build_features.R; any counsel in the case,
#          so approximate), by court; firms shown as letters, names only in the .rds
# (3) the aliased "no defendant listed" level: cross-tab with first_defendant_type.
#
# Outputs, in ~/scales_project/checks/ (court codes, counts and shares; no case, party, judge or
# firm names):  weak_blocks_eigen.csv, weak_blocks_influence.csv, weak_blocks_by_court.csv,
#               weak_blocks_firms.csv; weak_blocks.rds (also holds the firm letter key)
# Batch job: 1 CPU, 32G, under an hour (no lm(), no dense X):
#   sbatch -c 1 --mem=32G -t 2:00:00 -o ~/reg_logs/10g_%j.log --wrap="bash -lc 'module load r; Rscript ~/scales_setup/r/10-g_check_weak_blocks.R'"
#   (--wrap runs under plain sh, where "module" doesn't exist; bash -l loads it)
# =============================================================================

r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))
source(file.path(r_dir, "00_sample.R"))
code_10a <- readLines(file.path(r_dir, "10-a_ols_full_run4.R"))
code_10a <- code_10a[!grepl(paste0("source(file.path(r_dir, ", '"00_sample.R"))'), code_10a, fixed = TRUE)]   # already sourced above
k9 <- grep("# ---- Step 9.", code_10a, fixed = TRUE); if (length(k9) != 1) stop("Can't find step 9 in 10-a_ols_full_run4.R.")
eval(parse(text = code_10a[seq_len(k9 - 1)]))                    # 10-a's steps 1-8: d, X, y, grp, b, aliased, resid, XtX
checks_dir <- file.path(project_dir, "checks"); dir.create(checks_dir, showWarnings = FALSE)
options(width = 200)
cn <- colnames(X); ka <- setdiff(seq_len(ncol(X)), aliased)
anon <- function(nm) ifelse(grp[match(nm, cn)] %in% "judge_group", paste0("judge_group[col ", match(nm, cn), "]"), nm)
cat(sprintf("Refit: %s cases, %d columns, %d aliased.\n", format(nrow(X), big.mark = ","), ncol(X), length(aliased)))
cf <- file.path(project_dir, "models", "reg", "ols_run4_full_standalone_coefficients.csv")
if (file.exists(cf)) {
  co <- read.csv(cf, stringsAsFactors = FALSE)
  if (identical(co$term, cn)) cat(sprintf("Coefficients equal 10-a's: largest difference %.2g\n", max(abs(co$coefficient - b))))
  else cat("NOTE: 10-a's saved terms differ from this refit.\n")
}
Bk <- solve(XtX[ka, ka])                                         # (X'X)^-1 on the non-aliased columns
Xk <- X[, ka, drop = FALSE]
out <- list()

# ---- (1) diversity_residence vs jurisdiction --------------------------------------------------
cat("\n==== (1) diversity_residence and jurisdiction ====\n")
juris <- as.character(d$jurisdiction); dres <- as.character(d$diversity_residence)
rclass <- ifelse(dres == "not diversity", "not diversity",
          ifelse(dres %in% c("no FJC record", "not recorded", "diversity, not recorded", "(NA)"), dres, "a residence pair"))
t1a <- table(jurisdiction = juris, residence = rclass)
cat("a. jurisdiction x diversity_residence class\n"); print(t1a)
mism <- (juris == "Diversity") != (dres != "not diversity")
cat(sprintf("   Cases where 'jurisdiction = Diversity' and 'residence is not \"not diversity\"' disagree: %d, in %d consolidation group(s), %d court(s).\n",
            sum(mism), length(unique(d$cons_group[mism])), length(unique(d$court[mism]))))
if (any(mism)) { cat("   Those cases by jurisdiction / residence:\n"); print(table(jurisdiction = juris[mism], residence = dres[mism])) }

# b. weakest directions of the design (columns scaled to length 1)
sc <- 1 / sqrt(diag(XtX)[ka]); S <- XtX[ka, ka] * outer(sc, sc)
ev <- eigen(S, symmetric = TRUE); nk <- length(ka)
low <- order(ev$values)[1:min(5, nk)]
eig <- do.call(rbind, lapply(seq_along(low), function(r) {
  v <- ev$vectors[, low[r]]; top <- order(-abs(v))[1:min(12, nk)]
  data.frame(rank_from_smallest = r, eigenvalue = ev$values[low[r]], term = anon(cn[ka][top]), group = grp[ka][top],
             loading = round(v[top], 4))
}))
cat("\nb. The 5 smallest eigenvalues of the scaled X'X (largest is", signif(max(ev$values), 3), ") and the columns loading on each\n")
for (r in unique(eig$rank_from_smallest)) {
  e <- eig[eig$rank_from_smallest == r, ]
  cat(sprintf("  #%d  eigenvalue %.3g: %s\n", r, e$eigenvalue[1],
              paste(sprintf("%s (%.2f)", e$term[abs(e$loading) >= 0.05], e$loading[abs(e$loading) >= 0.05]), collapse = ", ")))
}
write.csv(eig, file.path(checks_dir, "weak_blocks_eigen.csv"), row.names = FALSE)

# c. the cases that pin down the weakest direction that involves diversity_residence
div_dir <- NA
for (r in seq_along(low)) {
  e <- eig[eig$rank_from_smallest == r, ]
  if (any(e$group %in% "diversity_residence" & abs(e$loading) >= 0.05)) { div_dir <- r; break }
}
if (is.na(div_dir)) cat("\nc. No one of the 5 weakest directions involves diversity_residence.\n") else {
  v <- ev$vectors[, low[div_dir]] * sc                           # back to the unscaled columns
  xv <- as.vector(Xk %*% v)
  thr <- 0.1 * max(abs(xv))
  idc <- abs(xv) > thr
  ng <- length(unique(d$cons_group[idc]))
  cat(sprintf("\nc. Weakest direction #%d (involves diversity_residence): X v is non-trivial (|X v| > 10%% of its max) in %d case(s),\n   %d consolidation group(s), %d court(s); share of sum (X v)^2 from those cases %.4f.\n",
              div_dir, sum(idc), ng, length(unique(d$court[idc])), sum(xv[idc]^2) / sum(xv^2)))
  if (any(idc)) {
    cat("   Their jurisdiction / residence:\n"); print(table(jurisdiction = juris[idc], residence = dres[idc]))
    cat("   Their courts (codes):", paste(names(sort(table(as.character(d$court[idc])), decreasing = TRUE)), collapse = ", "), "\n")
  }
  cat(sprintf("d. If those %d group(s) are the only information, a group bootstrap misses all of them in about exp(-%d) = %.1f%% of resamples\n   (10-d: 5.1%% under 'groups', 4.7%% under 'groups within court').\n",
              ng, ng, 100 * exp(-ng)))
  out$div <- list(n_cases = sum(idc), n_groups = ng, courts = table(as.character(d$court[idc])), juris = juris[idc], residence = dres[idc])
}

# ---- (2) influence of consolidation groups on single coefficients ------------------------------
cat("\n==== (2) Which clusters drive a coefficient ====\n")
targets <- intersect(c("defendant_firm_appearedrank 161-180", "defendant_firm_appearedrank 141-160", "jurisdictionDiversity"), cn[ka])
gid <- as.integer(factor(d$cons_group)); G <- sparseMatrix(i = seq_along(gid), j = gid, x = 1)
cid <- factor(d$court); Gc <- sparseMatrix(i = seq_along(cid), j = as.integer(cid), x = 1)
grp_size <- tabulate(gid); grp_court <- as.character(d$court)[match(seq_len(max(gid)), gid)]
refit <- function(drop_rows, j) {                                # exact refit without some cases
  Xd <- Xk[drop_rows, , drop = FALSE]
  q <- qr(XtX[ka, ka] - as.matrix(crossprod(Xd)), tol = 1e-9)   # pivoted QR as in 10-a: a column left
  bb <- qr.coef(q, as.vector(crossprod(Xk, y) - crossprod(Xd, y[drop_rows])))   # with no cases gives NA
  if (q$rank < length(ka) && j %in% q$pivot[-seq_len(q$rank)]) NA else bb[j]
}
infl <- list(); bycourt <- list()
for (tm in targets) {
  j <- match(tm, cn[ka]); w <- as.vector(Bk[j, ])
  h <- as.vector(Xk %*% w) * resid                                # each case's influence
  IFg <- as.vector(crossprod(G, h)); IFc <- as.vector(crossprod(Gc, h))
  ord <- order(-IFg^2); tot <- sum(IFg^2)
  inlev <- if (tm %in% cn) as.vector(X[, tm] != 0) else rep(FALSE, nrow(X))
  lev_in_g <- as.vector(crossprod(G, as.numeric(inlev)))
  cat(sprintf("\n-- %s: coefficient %.4f, group sandwich SE (no small-sample factor) %.4f; %d cases in the level\n",
              tm, b[ka][j], sqrt(tot), sum(inlev)))
  cat(sprintf("   share of the sandwich variance from the top 1 / 5 / 10 / 50 groups: %s (out of %s groups with any influence)\n",
              paste(sprintf("%.3f", sapply(c(1, 5, 10, 50), function(k) sum(IFg[ord[seq_len(min(k, length(ord)))]]^2) / tot)), collapse = " / "),
              format(sum(IFg != 0), big.mark = ",")))
  top <- ord[1:min(10, length(ord))]
  tt <- data.frame(term = tm, rank = seq_along(top), share_of_variance = round(IFg[top]^2 / tot, 4), influence = signif(IFg[top], 3),
                   group_cases = grp_size[top], group_cases_in_level = lev_in_g[top], court = grp_court[top])
  print(tt[, -1], row.names = FALSE); infl[[tm]] <- tt
  co_ord <- order(-IFc^2)
  bc <- data.frame(term = tm, court = levels(cid), cases_in_level = as.vector(crossprod(Gc, as.numeric(inlev))),
                   influence = signif(IFc, 3), share_of_court_variance = round(IFc^2 / sum(IFc^2), 4))[co_ord, ]
  cat("   By court (what the court-clustered SE sees), top 8:\n"); print(head(bc[, -1], 8), row.names = FALSE)
  bycourt[[tm]] <- bc
  cat("   Refitted without the most influential groups (exact):", paste(sapply(c(1, 5, 10), function(k) {
    rows <- which(gid %in% ord[1:k]); sprintf("drop top %d (%d cases): %s", k, length(rows), formatC(refit(rows, j), digits = 4, format = "f")) }), collapse = "; "), "\n")
  if (any(inlev)) {
    lc <- sort(table(as.character(d$court[inlev])), decreasing = TRUE)
    cat("   The level's cases by court (top 8):", paste(sprintf("%s %d", names(lc)[1:min(8, length(lc))], lc[1:min(8, length(lc))]), collapse = ", "), "\n")
    jtop <- sort(table(as.character(d$judge_group[inlev])), decreasing = TRUE)
    cat(sprintf("   Share of the level's cases before its single most common judge: %.1f%%; top 5 judges: %.1f%%\n",
                100 * jtop[1] / sum(inlev), 100 * sum(jtop[1:min(5, length(jtop))]) / sum(inlev)))
    cat(sprintf("   Mean residual in the level %.3f; by court (top 5 courts by cases): %s\n", mean(resid[inlev]),
                paste(sprintf("%s %.3f", names(lc)[1:min(5, length(lc))], sapply(names(lc)[1:min(5, length(lc))], function(cc) mean(resid[inlev & d$court == cc]))), collapse = ", ")))
  }
}
write.csv(do.call(rbind, infl), file.path(checks_dir, "weak_blocks_influence.csv"), row.names = FALSE)
write.csv(do.call(rbind, bycourt), file.path(checks_dir, "weak_blocks_by_court.csv"), row.names = FALSE)

# e. BCG 161-180 firms among the rank 161-180 cases' counsel
tm <- "defendant_firm_appearedrank 161-180"
firm_tab <- NULL
cfile <- file.path(pq, "counsel.parquet"); ffile <- file.path(dirname(r_dir), "reference", "large_firms_bcg_2026.csv")
if (tm %in% cn && file.exists(cfile) && file.exists(ffile)) {
  clean_sql <- function(x) sprintf(                               # as in 01_build_features.R
    "trim(regexp_replace(regexp_replace(regexp_replace(' ' || trim(regexp_replace(regexp_replace(
       replace(replace(lower(strip_accents(coalesce(CAST(%s AS VARCHAR), ''))), '+', ' & '), '&', ' & '),
       '[^a-z0-9& ]+', ' ', 'g'), ' +', ' ', 'g')) || ' ', ' (& )+', ' ', 'g'), ' (and )+', ' ', 'g'), ' +', ' ', 'g'))", x)
  drop_and <- function(x) trimws(gsub(" +", " ", gsub(" (& |and )+", " ", paste0(" ", x, " "))))
  firms <- read.csv(ffile, colClasses = "character"); firms <- firms[firms$rank_bucket == "161-180", ]
  fp <- do.call(rbind, lapply(seq_len(nrow(firms)), function(i)
    data.frame(prefix = drop_and(trimws(strsplit(firms$match_prefixes[i], "|", fixed = TRUE)[[1]])), firm = firms$firm[i])))
  lev_ucid <- data.frame(ucid = d$ucid[X[, tm] != 0], court = as.character(d$court[X[, tm] != 0]), resid = resid[X[, tm] != 0])
  dbWriteTable(con, "wb_lev", lev_ucid, temporary = TRUE, overwrite = TRUE)
  dbWriteTable(con, "wb_fp", fp, temporary = TRUE, overwrite = TRUE)
  m <- dbGetQuery(con, sprintf("
    WITH k AS (SELECT DISTINCT k.ucid, %s AS fm FROM '%s' k JOIN wb_lev l USING (ucid))
    SELECT DISTINCT k.ucid, f.firm FROM k JOIN wb_fp f ON k.fm = f.prefix OR starts_with(k.fm, f.prefix || ' ')", clean_sql("k.office_name"), cfile))
  m <- merge(m, lev_ucid, by = "ucid")
  cat(sprintf("\ne. %s: %d of %d cases have counsel from a BCG 161-180 firm (any counsel in the case).\n",
              tm, length(unique(m$ucid)), nrow(lev_ucid)))
  if (nrow(m)) {
    fn <- sort(table(m$firm), decreasing = TRUE)
    key <- data.frame(letter = paste("firm", LETTERS[seq_along(fn)]), firm = names(fn))
    m$letter <- key$letter[match(m$firm, key$firm)]
    firm_tab <- do.call(rbind, lapply(key$letter, function(L) { x <- m[m$letter == L, ]; cc <- sort(table(x$court), decreasing = TRUE)
      data.frame(firm = L, cases = nrow(x), top_court = names(cc)[1], share_in_top_court = round(cc[[1]] / nrow(x), 3),
                 n_courts = length(cc), mean_residual = round(mean(x$resid), 3)) }))
    print(firm_tab, row.names = FALSE)
    write.csv(firm_tab, file.path(checks_dir, "weak_blocks_firms.csv"), row.names = FALSE)
    out$firm_key <- key
  }
} else cat("\ne. counsel.parquet or the BCG list not found: the firm check is skipped.\n")

# ---- (3) the aliased "no defendant listed" level ------------------------------------------
cat("\n==== (3) The aliased defendant_firm_appeared level ====\n")
print(table(defendant_firm_appeared_no_defendant = d$defendant_firm_appeared == "no defendant listed",
            first_defendant_type_no_defendant = d$first_defendant_type == "no defendant listed"))
cat("Aliased columns:", paste(anon(cn[aliased]), collapse = "; "), "\n")

out$eigen <- eig; out$influence <- infl; out$by_court <- bycourt; out$firms <- firm_tab
saveRDS(out, file.path(checks_dir, "weak_blocks.rds"))
cat("\nSaved weak_blocks_*.csv and weak_blocks.rds in", checks_dir, "\n")
