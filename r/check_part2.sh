#!/bin/bash
# =============================================================================
# check_part2.sh — status of the Part 2 batch jobs and their outputs (Josh, 26 Nov 2026; change 116).
# Reads only: Slurm's records, ~/reg_logs, and the file list in models/reg. Changes nothing.
# Run it with bash (it is not a tcsh script), from any directory on FarmShare:
#   bash ~/scales_setup/r/check_part2.sh                          the 10-c and 10-d jobs (2027364, 2027365)
#   bash ~/scales_setup/r/check_part2.sh 2027364 2027365 2031234  those jobs (add the combine / 10-f IDs)
# Sections: 1 the queue; 2 your jobs since yesterday; 3 per job: task states, failed tasks, log
# tails; 4 logs from the last 2 days that mention an error; 5 bootstrap chunk files (20 per
# scheme); 6 the output files, with time and size; 7 the tail of the newest combine and Wald logs
# (their summaries: SE ratios, the joint tests).
# =============================================================================

P=${SCALES_PROJECT:-$HOME/scales_project}
L=$HOME/reg_logs
R=$P/models/reg
ids=("$@"); [ ${#ids[@]} -eq 0 ] && ids=(2027364 2027365)
bad='Error|Execution halted|oom|OUT_OF_MEMORY|CANCELLED|TIME LIMIT|Killed'

echo "=== 1. In the queue now ==="
squeue -u "$USER" -o '%.20i %.14j %.10T %.11M %.25R'
echo
echo "=== 2. Your jobs since yesterday (one line per job or array task) ==="
sacct -u "$USER" -S "$(date -d yesterday +%F)" -X -o JobID%20,JobName%14,State%22,Elapsed,ExitCode
echo

for id in "${ids[@]}"; do
  echo "=== 3. Job $id ==="
  echo "Task states:"
  sacct -j "$id" -X -n -o State%22 | awk '{print $1}' | sort | uniq -c
  nb=$(sacct -j "$id" -X -n -o JobID%22,State%22 | awk '$2 !~ /^(COMPLETED|RUNNING|PENDING)$/' | wc -l)
  if [ "$nb" -gt 0 ]; then
    echo "Tasks that didn't complete:"
    sacct -j "$id" -X -n -o JobID%22,State%22,Elapsed,ExitCode | awk '$2 !~ /^(COMPLETED|RUNNING|PENDING)$/'
  fi
  echo "Peak memory and time (finished steps):"
  sacct -j "$id" -n -o JobID%22,State%14,Elapsed,MaxRSS | awk '$4 != "" && $1 ~ /batch$/' | sort -k4 -h | tail -3
  logs=$(ls "$L"/*_"$id".out "$L"/*_"$id"_*.out 2>/dev/null)
  nl=$(echo "$logs" | grep -c .)
  if [ "$nl" -eq 0 ]; then
    echo "No log in $L for this job yet."
  elif [ "$nl" -eq 1 ]; then
    echo "--- last 25 lines of $logs ---"; tail -n 25 "$logs"
  else
    ne=$(grep -l -E "$bad" $logs 2>/dev/null | wc -l)
    echo "$nl logs; $ne mention an error. Last line of each:"
    for f in $logs; do printf '  %-38s %s\n' "$(basename "$f")" "$(tail -n 1 "$f" | cut -c1-110)"; done
    for f in $(grep -l -E "$bad" $logs 2>/dev/null | head -3); do
      echo "--- last 20 lines of $(basename "$f") ---"; tail -n 20 "$f"
    done
  fi
  echo
done

echo "=== 4. Logs from the last 2 days that mention an error ==="
el=$(find "$L" -name '*.out' -mtime -2 2>/dev/null | xargs -r grep -l -E "$bad" 2>/dev/null)
if [ -z "$el" ]; then echo "None."; else for f in $el; do echo "$(basename "$f"): $(grep -m1 -E "$bad" "$f" | cut -c1-120)"; done; fi
echo

echo "=== 5. Bootstrap chunks in $R/boot (expect 20 per scheme) ==="
for s in groups groups_within_court; do
  n=$(ls "$R"/boot/ols_boot_"$s"_[0-9][0-9].rds 2>/dev/null | wc -l)
  echo "  $s: $n of 20"
done
echo

echo "=== 6. Output files ==="
for f in ols_run4_full_standalone_coefficients.csv \
         ols_run4_holdout_coefficients.csv ols_run4_train_vs_holdout.csv \
         ols_run4_bootstrap_ci.csv \
         ols_run4_vcov.rds ols_run4_wald_tests.csv \
         ols_run4_multiple_testing.csv ols_run4_multiple_testing_summary.csv \
         ols_run4_reference_levels.csv ols_run4_judge_reference_by_court.csv ols_run4_reference_judges.rds; do
  if [ -f "$R/$f" ]; then printf '  %-42s %s  %s\n' "$f" "$(date -r "$R/$f" '+%b %d %H:%M')" "$(du -h "$R/$f" | cut -f1)"
  else printf '  %-42s MISSING\n' "$f"; fi
done
hl=$P/models/holdout/holdout_use_log.csv
if [ -f "$hl" ]; then echo "  holdout_use_log.csv: $(($(wc -l < "$hl") - 1)) uses logged; last: $(tail -n 1 "$hl" | cut -c1-100)"; fi
echo

echo "=== 7. Newest combine and Wald logs ==="
for pat in 'boot_comb_*.out' '*wald*.out'; do
  f=$(ls -t "$L"/$pat 2>/dev/null | head -1)
  if [ -n "$f" ]; then echo "--- last 30 lines of $(basename "$f") ---"; tail -n 30 "$f"; echo
  else echo "No log matching $pat yet."; fi
done
