# =============================================================================
# 10-d_ols_bootstrap_run4.R — Part 2, 3(c): bootstrap confidence intervals for every coefficient
# of 10-a's OLS (run 4, log(1 + duration)), on the TRAINING cases (Josh, 26 Nov 2026; change 112).
# TRAINING CASES ONLY; the holdout is not read.
#
# Two resampling schemes, 1,000 resamples each:
#   groups               consolidation groups drawn with replacement from all groups (a lead
#                        case and its members stay together; most groups are one case)
#   groups_within_court  in each court, its groups drawn with replacement (every court keeps its
#                        number of groups, so every court is in every resample)
# Each resample refits 10-a's model on 10-a's design (same columns, references, cells) with each
# case weighted by how many times its group was drawn: b = (X'WX)^-1 X'Wy by the same pivoted QR.
# Nothing else is rebuilt, so a resample takes seconds.
#
# When a coefficient isn't estimable in a resample it is recorded as missing, not 0:
#   - its column is aliased in that resample (e.g. its level wasn't drawn), or
#   - its column is part of a NEW exact dependence in that resample (e.g. a court's "other" cases
#     weren't drawn, so its judge columns add up to the court column and QR drops one of them):
#     every column in that dependence is missing, because what those coefficients compare has
#     changed in that resample.
# An interval is reported only for coefficients estimable in at least 95% of resamples
# (min_share); for the rest, the number of resamples is reported and the interval left blank.
# Intervals: percentile (2.5% and 97.5% of the resampled estimates), with the bootstrap SE.
#
# How to run (FarmShare): 40 array tasks of 50 resamples (tasks 1-20 groups, 21-40 groups within
# court), then one combine step:
#   sbatch --array=1-40 ... --wrap="... Rscript ~/scales_setup/r/10-d_ols_bootstrap_run4.R"
#   Rscript ~/scales_setup/r/10-d_ols_bootstrap_run4.R combine
# A task's resamples are seeded by resample number, so they don't depend on how the work is split.
# Outputs: models/reg/boot/ols_boot_<scheme>_<chunk>.rds (each task);
#          models/reg/ols_run4_bootstrap_ci.csv (combine): per term, for each scheme, the number of
#          resamples it was estimable in, the bootstrap SE and percentile interval, next to 10-a's
#          coefficient, sandwich SE and 95% CI (the reported one, and the group-clustered one, which
#          matches the resampling unit), with the ratios of SEs and widths against each.
# Each task: 1 CPU, 24G, < 2 h. Combine: no data, a minute.
# =============================================================================

n_boot <- 1000                 # resamples per scheme
n_tasks <- 20                  # array tasks per scheme (n_boot / n_tasks resamples each)
min_share <- 0.95              # report an interval only if estimable in at least this share
alpha <- 0.05
schemes <- c("groups", "groups_within_court")

r_dir <- path.expand(Sys.getenv("SCALES_R_DIR", "~/scales_setup/r"))
project_dir <- path.expand(Sys.getenv("SCALES_PROJECT", "~/scales_project"))
boot_dir <- file.path(project_dir, "models", "reg", "boot"); dir.create(boot_dir, showWarnings = FALSE, recursive = TRUE)
args <- commandArgs(TRUE)

if (length(args) && args[1] == "combine") {
  # ---- Combine ------------------------------------------------------------------------------------
  tf <- file.path(project_dir, "models", "reg", "ols_run4_full_standalone_coefficients.csv")
  if (!file.exists(tf)) stop("10-a's coefficients file isn't there: ", tf)
  tr <- read.csv(tf, stringsAsFactors = FALSE)
  G_tr <- tr$n_courts[tr$term == "(Intercept)"]
  crit <- ifelse(tr$se_usable, qt(1 - alpha / 2, G_tr - 1), qnorm(1 - alpha / 2))
  # Two sandwich comparisons: the reported SE (court-clustered where usable, as in part (a)), and
  # the consolidation-group SE for every term - the clustering that matches how both schemes
  # resample (by group), so the "_group" ratios compare bootstrap with formula at the same level.
  zg <- qnorm(1 - alpha / 2)
  out <- data.frame(term = tr$term, group = tr$group, coefficient = ifelse(tr$aliased, NA, tr$coefficient),
                    se_sandwich = tr$se_reported, se_type = tr$se_type,
                    ci_low_sandwich = tr$coefficient - crit * tr$se_reported, ci_high_sandwich = tr$coefficient + crit * tr$se_reported,
                    se_sandwich_group = tr$se_cluster_group,
                    ci_low_sandwich_group = tr$coefficient - zg * tr$se_cluster_group, ci_high_sandwich_group = tr$coefficient + zg * tr$se_cluster_group)
  summ <- list()
  for (s in schemes) {
    fs <- list.files(boot_dir, sprintf("^ols_boot_%s_[0-9]+\\.rds$", s), full.names = TRUE)
    if (!length(fs)) { cat("No resamples for", s, "- skipped.\n"); next }
    parts <- lapply(fs, readRDS)
    if (!all(vapply(parts, function(p) identical(p$terms, tr$term), TRUE))) stop(s, ": resample files have different terms from 10-a's file.")
    reps <- unlist(lapply(parts, `[[`, "reps"))
    if (anyDuplicated(reps)) stop(s, ": the same resample number appears twice.")
    B <- do.call(rbind, lapply(parts, `[[`, "coef"))
    n_ok <- colSums(!is.na(B)); share <- n_ok / nrow(B)
    ok <- share >= min_share
    q <- apply(B, 2, function(z) if (sum(!is.na(z)) >= 2) quantile(z, c(alpha / 2, 1 - alpha / 2), na.rm = TRUE) else c(NA, NA))
    se_b <- apply(B, 2, sd, na.rm = TRUE)
    pre <- if (s == "groups") "grp_" else "wc_"
    out[[paste0(pre, "n_resamples")]] <- nrow(B)
    out[[paste0(pre, "n_estimable")]] <- n_ok
    out[[paste0(pre, "se_boot")]] <- ifelse(ok, se_b, NA)
    out[[paste0(pre, "ci_low")]] <- ifelse(ok, q[1, ], NA)
    out[[paste0(pre, "ci_high")]] <- ifelse(ok, q[2, ], NA)
    out[[paste0(pre, "se_ratio")]] <- out[[paste0(pre, "se_boot")]] / out$se_sandwich
    out[[paste0(pre, "width_ratio")]] <- (out[[paste0(pre, "ci_high")]] - out[[paste0(pre, "ci_low")]]) / (out$ci_high_sandwich - out$ci_low_sandwich)
    out[[paste0(pre, "se_ratio_group")]] <- out[[paste0(pre, "se_boot")]] / out$se_sandwich_group
    out[[paste0(pre, "width_ratio_group")]] <- (out[[paste0(pre, "ci_high")]] - out[[paste0(pre, "ci_low")]]) / (out$ci_high_sandwich_group - out$ci_low_sandwich_group)
    out[[paste0(pre, "sandwich_estimate_in_ci")]] <- out$coefficient >= out[[paste0(pre, "ci_low")]] & out$coefficient <= out[[paste0(pre, "ci_high")]]
    summ[[s]] <- data.frame(scheme = s, n_resamples = nrow(B), resamples_with_new_dependence = sum(unlist(lapply(parts, `[[`, "n_new_missing")) > 0))
  }
  f <- file.path(project_dir, "models", "reg", "ols_run4_bootstrap_ci.csv")
  write.csv(out, f, row.names = FALSE)
  options(width = 200)
  print(do.call(rbind, summ), row.names = FALSE)
  for (pre in intersect(c("grp_", "wc_"), sub("n_resamples", "", grep("n_resamples", names(out), value = TRUE)))) {
    cat(sprintf("\n%s: by variable - terms with an interval; median bootstrap SE / sandwich SE and width ratio,\n  against the reported SE (court where usable) and against the group-clustered SE\n",
                if (pre == "grp_") "groups" else "groups_within_court"))
    has <- !is.na(out[[paste0(pre, "se_boot")]]) & !is.na(out$se_sandwich)
    md <- function(v, i) round(median(out[[paste0(pre, v)]][i][has[i]]), 3)
    print(do.call(rbind, lapply(split(seq_len(nrow(out)), out$group), function(i) data.frame(
      group = out$group[i[1]], terms = length(i), with_interval = sum(has[i]),
      se_type = paste(sort(unique(out$se_type[i][has[i]])), collapse = "/"),
      se_ratio_reported = md("se_ratio", i), width_ratio_reported = md("width_ratio", i),
      se_ratio_group = md("se_ratio_group", i), width_ratio_group = md("width_ratio_group", i)))), row.names = FALSE)
  }
  cat("\nSaved", f, "\n")
  quit(save = "no")
}

# ---- A task: which scheme and which resamples ------------------------------------------------------
task <- as.integer(Sys.getenv("SLURM_ARRAY_TASK_ID", if (length(args)) args[1] else NA))
if (is.na(task) || task < 1 || task > 2 * n_tasks) stop(sprintf("Give a task number 1-%d (or run as an array job), or the word combine.", 2 * n_tasks))
scheme <- schemes[(task - 1) %/% n_tasks + 1]
chunk <- (task - 1) %% n_tasks + 1
per <- n_boot / n_tasks
reps <- (chunk - 1) * per + seq_len(per)
cat(sprintf("Task %d: scheme %s, resamples %d-%d\n", task, scheme, min(reps), max(reps)))

# ---- 10-a's steps 1-8 (the cases, the design, the full-data fit) -----------------------------------
code_10a <- readLines(file.path(r_dir, "10-a_ols_full_run4.R"))
k <- grep("# ---- Step 9.", code_10a, fixed = TRUE); if (length(k) != 1) stop("Can't find step 9 in 10-a_ols_full_run4.R.")
eval(parse(text = code_10a[seq_len(k - 1)]))
p <- ncol(X); n <- nrow(X)

g <- as.integer(factor(d$cons_group)); G <- max(g)
groups_by_court <- split(seq_len(G), d$court[match(seq_len(G), g)])
weights_for <- function(r) {
  set.seed(226000 + 10000 * match(scheme, schemes) + r)
  pick <- if (scheme == "groups") sample.int(G, G, replace = TRUE)
          else unlist(lapply(groups_by_court, function(z) z[sample.int(length(z), length(z), replace = TRUE)]), use.names = FALSE)
  tabulate(pick, G)[g]
}
fit_w <- function(w) {
  XtWX <- as.matrix(crossprod(X, Diagonal(x = w) %*% X))
  q <- qr(XtWX, tol = 1e-9)
  bb <- qr.coef(q, as.vector(crossprod(X, w * y)))
  kept <- q$pivot[seq_len(q$rank)]
  al <- setdiff(seq_len(p), kept); new <- setdiff(al, aliased)
  miss <- al
  if (length(new)) {          # columns in a new dependence: each new aliased column = kept columns x A
    A <- qr.coef(q, XtWX[, new, drop = FALSE])
    involved <- kept[rowSums(abs(as.matrix(A)[kept, , drop = FALSE]) > 1e-6) > 0]
    miss <- union(miss, involved)
  }
  bb[miss] <- NA
  list(b = unname(bb), n_new = length(setdiff(miss, aliased)))
}

# Self-check: every weight 1 must give 10-a's coefficients and nothing new missing.
chk <- fit_w(rep(1, n)); ka <- setdiff(seq_len(p), aliased)
if (chk$n_new || max(abs(chk$b[ka] - b[ka])) > 1e-8) stop("Self-check failed: weights of 1 don't reproduce 10-a's fit - stopping.")
cat("Self-check: weights of 1 reproduce 10-a's coefficients.\n")

t0 <- Sys.time()
coef_m <- matrix(NA_real_, length(reps), p); n_new <- integer(length(reps))
for (i in seq_along(reps)) {
  f <- fit_w(weights_for(reps[i])); coef_m[i, ] <- f$b; n_new[i] <- f$n_new
  if (i == 1 || i %% 10 == 0) cat(sprintf("  resample %d done (%s)\n", reps[i], format(round(Sys.time() - t0, 1))))
}
of <- file.path(boot_dir, sprintf("ols_boot_%s_%02d.rds", scheme, chunk))
saveRDS(list(scheme = scheme, chunk = chunk, reps = reps, terms = colnames(X), coef = coef_m, n_new_missing = n_new,
             n_cases = n, n_groups = G), of)
cat(sprintf("Saved %s (%d resamples; %d with a new dependence)\n", of, length(reps), sum(n_new > 0)))
