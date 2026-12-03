# =============================================================================
# 10-i_ie_regression_top20.R — Part 2, 4(b)-(d): interacted-effects (IE) regression for the top-20
# defense firm (lecture 14, slides 13-24; Lin's estimator) (Josh, 2 Dec 2026; change 123).
# TRAINING CASES ONLY; the holdout is not read.
#
# Same cases, treatment, control group and covariates as 10-h (whose data steps are run here):
#   W = 1 top-20 defense firm, W = 0 defense counsel from a firm not on the BCG list; outcome
#   log(1 + duration); every filing-time covariate and the judge as main effects.
# Model:  Y ~ W + X + W x (Z - mean(Z))
#   Z, the treatment-effect modifiers (each centered at its mean over all cases in the sample):
#     nos_group           nature of suit grouped: contract (110-196), real property (210-290),
#                         torts (310-368, 370-385), civil rights (440-448), labor (710-799),
#                         IP (820-840), securities (850), consumer credit (480, 485), other
#     diversity           jurisdiction = Diversity
#     removed             arrival_route = removed from state court
#     class_action        class_action_alleged = yes
#     log_plaintiffs      log(1 + n_plaintiffs)
#     log_defendants      log(1 + n_defendants)
#     county_class        county_area_class: urban, suburban, rural, out of state, other
#                         (US territory, non-US, unmatched, no FJC record)
#   For a categorical modifier, one centered dummy per level except its most common (reference).
#   Two specifications:
#     filing              the seven above (all fixed at filing)
#     with_consolidated   also is_consolidated, as a main effect AND a modifier. Consolidation can
#                         happen after the defense firm is hired, so it may be affected by the
#                         treatment (lecture 14, slide 7): reported for comparison only.
# What is reported (court-clustered sandwich SEs, HC1 factor, t on courts - 1 df; group-clustered too):
#   - beta_W: the ATE at the mean of Z (slide 14); implied ATT = beta_W + beta_WZ (mean Z among treated - mean Z)
#   - each beta_WZ with its t-test (slide 24): H0 no heterogeneity along that column
#   - Wald tests: all interactions jointly, and each multi-column modifier (nos_group, county_class)
#   - CATE by level (slide 20): CATE = beta_W + beta_WZ (z - mean Z), changing ONE modifier at a time
#     with the others at their means; counts at 1, 2, 5 and 10 parties
#   - Bonferroni and B-H across the interaction t-tests within each specification
# Outputs (models/reg/; codes and estimates only):
#   ie_top20_coefficients.csv   W and the interaction terms, both specifications
#   ie_top20_wald.csv           joint tests
#   ie_top20_cate.csv           CATE by modifier level
# Batch job: 1 CPU, 32G, well under an hour:
#   sbatch -c 1 --mem=32G -t 2:00:00 -o ~/reg_logs/10i_%j.log --wrap="bash -lc 'module load r; Rscript ~/scales_setup/r/10-i_ie_regression_top20.R'"
# =============================================================================

r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))
source(file.path(r_dir, "00_sample.R"))
code_10h <- readLines(file.path(r_dir, "10-h_aipw_top20.R"))
code_10h <- code_10h[!grepl(paste0("source(file.path(r_dir, ", '"00_sample.R"))'), code_10h, fixed = TRUE)]   # already sourced above
kl <- grep("# ---- Learners", code_10h, fixed = TRUE); if (length(kl) != 1) stop("Can't find the learners step in 10-h_aipw_top20.R.")
commandArgs <- function(...) "glmnet"                             # 10-h's argument check; no learner is fitted here
eval(parse(text = code_10h[seq_len(kl - 1)]))                    # 10-h's data and design: d, tr, y, X, cgrp, anon
rm(commandArgs)
W <- tr; n <- nrow(d); G_court <- length(unique(d$court)); alpha <- 0.05

# ---- The modifiers ------------------------------------------------------------------------------
cons <- dbGetQuery(con, "SELECT ucid, coalesce(is_consolidated, false) AS is_consolidated FROM train_fjc")
d$is_consolidated <- cons$is_consolidated[match(d$ucid, cons$ucid)] %in% TRUE
code <- suppressWarnings(as.integer(sub("^([0-9]+).*", "\\1", d$nature_suit)))
nos_group <- ifelse(is.na(code), "other",
  ifelse(code >= 110 & code <= 196, "contract", ifelse(code >= 210 & code <= 290, "real property",
  ifelse((code >= 310 & code <= 368) | (code >= 370 & code <= 385), "torts", ifelse(code >= 440 & code <= 448, "civil rights",
  ifelse(code >= 710 & code <= 799, "labor", ifelse(code >= 820 & code <= 840, "IP", ifelse(code == 850, "securities",
  ifelse(code %in% c(480, 485), "consumer credit", "other")))))))))
county <- ifelse(d$county_area_class %in% c("urban", "suburban", "rural", "out of state"), d$county_area_class, "other")
mods <- list(
  nos_group = nos_group,
  diversity = as.numeric(d$jurisdiction == "Diversity"),
  removed = as.numeric(d$arrival_route == "removed from state court"),
  class_action = as.numeric(d$class_action_alleged == "yes"),
  log_plaintiffs = log1p(d$n_plaintiffs),
  log_defendants = log1p(d$n_defendants),
  county_class = county,
  consolidated = as.numeric(d$is_consolidated))
# Z columns for a modifier: numeric -> itself; categorical -> dummies for every level but the most common
zcols <- function(v) {
  x <- mods[[v]]
  if (is.numeric(x)) return(setNames(list(x), v))
  lv <- setdiff(sort(unique(x)), names(which.max(table(x))))
  setNames(lapply(lv, function(l) as.numeric(x == l)), paste0(v, ": ", lv))
}
cat("\nModifier levels (cases / with a top-20 firm):\n")
for (v in c("nos_group", "county_class")) { tt <- table(mods[[v]], W); cat(" ", v, ":", paste(sprintf("%s %s/%s", rownames(tt), format(rowSums(tt), big.mark = ","), tt[, "1"]), collapse = "; "),
  "| reference:", names(which.max(table(mods[[v]]))), "\n") }
for (v in c("diversity", "removed", "class_action", "consolidated")) cat(sprintf("  %s: %.1f%% of cases, %.1f%% of top-20 cases\n", v, 100 * mean(mods[[v]]), 100 * mean(mods[[v]][W == 1])))

# ---- Fit one specification ---------------------------------------------------------------------
fit_ie <- function(spec, modifiers, extra_main = NULL) {
  Zl <- unlist(lapply(modifiers, zcols), recursive = FALSE)
  Zm <- do.call(cbind, Zl)
  zv <- rep(modifiers, vapply(modifiers, function(v) length(zcols(v)), 0L))
  ok <- apply(Zm, 2, function(z) var(z) > 0 && var(z[W == 1]) > 0 && var(z[W == 0]) > 0)   # must vary among treated and controls
  if (any(!ok)) cat(spec, ": left out (no variation among treated or controls):", paste(colnames(Zm)[!ok], collapse = "; "), "\n")
  Zm <- Zm[, ok, drop = FALSE]; zv <- zv[ok]; modifiers <- modifiers[modifiers %in% zv]
  zbar <- colMeans(Zm); zbar_t <- colMeans(Zm[W == 1, , drop = FALSE])
  WZ <- W * sweep(Zm, 2, zbar)
  colnames(WZ) <- paste0("W x ", colnames(Zm))
  Xm <- X
  if (!is.null(extra_main)) Xm <- cbind(Xm, Matrix(as.matrix(as.data.frame(extra_main)), sparse = TRUE))
  D <- cbind(1, W, Xm, Matrix(WZ, sparse = TRUE))
  colnames(D)[1:2] <- c("(Intercept)", "W")
  DtD <- as.matrix(crossprod(D)); q <- qr(DtD, tol = 1e-9)
  keep <- sort(q$pivot[seq_len(q$rank)])
  iw <- c(2, ncol(D) - ncol(WZ) + seq_len(ncol(WZ)))              # W and the interactions
  if (!all(iw %in% keep)) stop(spec, ": W or an interaction column is aliased: ", paste(colnames(D)[setdiff(iw, keep)], collapse = ", "))
  bk <- solve(DtD[keep, keep], as.vector(crossprod(D[, keep, drop = FALSE], y)))
  e <- y - as.vector(D[, keep, drop = FALSE] %*% bk)
  pos <- match(iw, keep)
  Brows <- solve(DtD[keep, keep])[pos, , drop = FALSE]           # rows of (D'D)^-1 for W and interactions
  H <- as.matrix(D[, keep, drop = FALSE] %*% t(Brows)) * e        # each case's contribution, n x k
  vcl <- function(g) { S <- rowsum(H, g); G <- nrow(S); G / (G - 1) * (n - 1) / (n - length(keep)) * crossprod(S) }
  Vc <- vcl(d$court); Vg <- vcl(d$cons_group)
  b <- bk[pos]; names(b) <- colnames(D)[iw]; dimnames(Vc) <- dimnames(Vg) <- list(names(b), names(b))
  r2 <- 1 - sum(e^2) / sum((y - mean(y))^2)
  cat(sprintf("\n==== %s: %s cases, %d columns (%d aliased), %d interactions, R^2 %.4f ====\n", spec, format(n, big.mark = ","), ncol(D), ncol(D) - length(keep), ncol(WZ), r2))
  list(spec = spec, b = b, Vc = Vc, Vg = Vg, zbar = zbar, zbar_t = zbar_t, zv = zv, zname = colnames(Zm), modifiers = modifiers)
}
tcrit <- qt(0.975, G_court - 1)
report <- function(f) {
  se_c <- sqrt(diag(f$Vc)); se_g <- sqrt(diag(f$Vg))
  co <- data.frame(spec = f$spec, term = names(f$b), modifier = c("(ATE at mean Z)", f$zv), estimate = f$b,
                   se_court = se_c, se_group = se_g, ci_low = f$b - tcrit * se_c, ci_high = f$b + tcrit * se_c,
                   p_court = 2 * pt(-abs(f$b / se_c), G_court - 1), p_group = 2 * pnorm(-abs(f$b / se_g)))
  ii <- -1
  co$p_bonferroni <- NA; co$p_bh <- NA
  co$p_bonferroni[ii] <- p.adjust(co$p_court[ii], "bonferroni"); co$p_bh[ii] <- p.adjust(co$p_court[ii], "BH")
  # implied ATT: beta_W + beta_WZ (mean Z among treated - mean Z)
  a <- c(1, f$zbar_t - f$zbar); att <- sum(a * f$b)
  att_se <- sqrt(as.numeric(t(a) %*% f$Vc %*% a))
  co <- rbind(co, data.frame(spec = f$spec, term = "implied ATT", modifier = "(ATT)", estimate = att, se_court = att_se,
                             se_group = sqrt(as.numeric(t(a) %*% f$Vg %*% a)), ci_low = att - tcrit * att_se, ci_high = att + tcrit * att_se,
                             p_court = 2 * pt(-abs(att / att_se), G_court - 1), p_group = NA, p_bonferroni = NA, p_bh = NA))
  co$pct_change <- 100 * (exp(co$estimate) - 1)
  rownames(co) <- NULL
  print(co[, c("term", "estimate", "se_court", "ci_low", "ci_high", "p_court", "p_bh", "pct_change")], digits = 3, row.names = FALSE)
  # Wald tests: all interactions; each multi-column modifier
  wald <- function(idx, label) {
    bb <- f$b[idx]; k <- length(idx)
    out <- lapply(list(court = f$Vc, group = f$Vg), function(V) { Vs <- V[idx, idx, drop = FALSE]
      if (qr(Vs)$rank < k) return(c(stat = NA, p = NA)); w <- as.numeric(t(bb) %*% solve(Vs, bb)); c(stat = w, p = NA) })
    data.frame(spec = f$spec, test = label, k = k,
               F_court = out$court[["stat"]] / k, p_court = pf(out$court[["stat"]] / k, k, G_court - 1, lower.tail = FALSE),
               chisq_group = out$group[["stat"]], p_group = pchisq(out$group[["stat"]], k, lower.tail = FALSE))
  }
  wl <- list(wald(seq_along(f$b)[-1], "all interactions (homogeneous effect)"))
  for (v in unique(f$zv)) { idx <- 1 + which(f$zv == v); if (length(idx) > 1) wl[[length(wl) + 1]] <- wald(idx, paste("modifier:", v)) }
  wt <- do.call(rbind, wl); cat("\nWald tests (court-clustered F on (k, courts - 1); group-clustered chi-squared)\n"); print(wt, digits = 3, row.names = FALSE)
  # CATE by level: one modifier changed at a time, the rest at their means
  cl <- list()
  for (v in f$modifiers) {
    x <- mods[[v]]; cols <- which(f$zv == v)
    vals <- if (v %in% c("log_plaintiffs", "log_defendants")) setNames(log1p(c(1, 2, 5, 10)), paste(c(1, 2, 5, 10), sub("log_", "", v)))
            else if (is.numeric(x)) setNames(c(0, 1), c("no", "yes")) else setNames(sort(unique(x)), sort(unique(x)))
    for (k in seq_along(vals)) {
      z <- f$zbar
      if (length(cols) == 1 && is.numeric(x)) z[cols] <- vals[[k]] else z[cols] <- as.numeric(sub(paste0(v, ": "), "", f$zname[cols]) == vals[[k]])
      a <- c(1, z - f$zbar); est <- sum(a * f$b); se <- sqrt(as.numeric(t(a) %*% f$Vc %*% a))
      cl[[length(cl) + 1]] <- data.frame(spec = f$spec, modifier = v, level = names(vals)[k],
        cases = if (is.numeric(x) && !v %in% c("log_plaintiffs", "log_defendants")) sum(x == vals[[k]]) else if (is.numeric(x)) sum(abs(x - vals[[k]]) < 1e-9) else sum(x == vals[[k]]),
        treated = if (is.numeric(x)) sum(abs(x - vals[[k]]) < 1e-9 & W == 1) else sum(x == vals[[k]] & W == 1),
        cate = est, se_court = se, ci_low = est - tcrit * se, ci_high = est + tcrit * se, pct_change = 100 * (exp(est) - 1))
    }
  }
  ct <- do.call(rbind, cl); cat("\nCATE by modifier level (others at their means; court-clustered SEs)\n")
  print(ct[, -1], digits = 3, row.names = FALSE)
  list(co = co, wald = wt, cate = ct)
}
filing_mods <- c("nos_group", "diversity", "removed", "class_action", "log_plaintiffs", "log_defendants", "county_class")
r1 <- report(fit_ie("filing", filing_mods))
r2 <- report(fit_ie("with_consolidated", c(filing_mods, "consolidated"), extra_main = list(consolidated_main = mods$consolidated)))

out_dir <- file.path(project_dir, "models", "reg")
write.csv(rbind(r1$co, r2$co), file.path(out_dir, "ie_top20_coefficients.csv"), row.names = FALSE)
write.csv(rbind(r1$wald, r2$wald), file.path(out_dir, "ie_top20_wald.csv"), row.names = FALSE)
write.csv(rbind(r1$cate, r2$cate), file.path(out_dir, "ie_top20_cate.csv"), row.names = FALSE)
cat("\nSaved ie_top20_coefficients.csv, ie_top20_wald.csv and ie_top20_cate.csv in", out_dir, "\n")
