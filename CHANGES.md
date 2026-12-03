# Changes to the SCALES setup scripts

This is a record of every edit to the scripts, for the project's AI-use disclosure. Edits were made by Claude Code (Claude Opus 5.5) unless marked otherwise.

---

## 2026-10-10

### Made by Josh: keep contact information
- **File:** `config.sh`
- **Change:** `KEEP_CONTACT_INFO="yes"`, with a comment explaining why.
- **Why:** I haven't decided yet whether city, state or email domain could be useful, so I'm keeping them for now.

### 1. A corrupted download now stops the pipeline
- **File:** `01_check_files.sh` (the case-archive check, and the event-log check when it is a `.gz`)
- **Before:** `gzip -t FILE && echo "OK"`. In bash, a failed command joined by `&&` doesn't stop a script, even with `set -e`. A corrupted file printed an error, and the 1–2 hour flattening step then ran anyway.
- **After:** if `gzip -t` fails, the script prints `STOP: ... Re-download it.` and exits with an error, so `run_all.sh` stops too.
- **Effect on outputs:** none.

### 2. Skipped files are reported, and a run that reads no cases stops
- **Files:** `flatten_scales.py`, `02_flatten_cases.sh`, `config.sh`
- **Before:** files in the tarball whose names didn't end in `.json` were skipped without a count. If the real archive used another extension (e.g. `.json.gz`), the script would read 0 cases and the pipeline would carry on as if all were well.
- **After:**
  - The first skipped file name is printed, and at the end there is a count of skipped files by extension.
  - If no cases at all are read, the script stops with an error.
  - New setting in `config.sh`: `EXPECTED_CASES=676809`. Step 02 passes it to the script (`--expected-cases`), which prints a warning if it read a different number. This is only a warning; nothing stops.
  - The final summary now also says how many cases could not be read.
- **Effect on outputs:** no tables or columns changed. Only the log messages are new.

### 3. A case that fails partway no longer leaves partial rows
- **File:** `flatten_scales.py` (the `Writers` class and the main loop)
- **Before:** each row was written to disk as soon as it was built. If a case failed partway, for example on bad text in one docket entry, its parties and lawyers were already saved but its `cases` row was not. That left rows that didn't link to any case, and the failed case was still added to the total.
- **After:** a case's rows are held in memory until the whole case has been read, then written together. If anything fails, all of that case's rows are thrown away and the case is listed in `parse_errors.csv`. Failed cases are no longer added to the "cases read" total. Text is also converted to UTF-8 while the case is being read, so a text-encoding problem counts as a failure of that case rather than happening halfway through writing it.
- **Effect on outputs:** every row in `parties`, `counsel`, `docket_entries` and `criminal_counts` now belongs to a case in `cases`. The tables and columns are unchanged.

### 4. Hidden Mac files in the archive are skipped
- **File:** `flatten_scales.py` (`iter_cases`)
- **Why:** listing the real archive showed a `._cross_sectional` entry, which means it was made on a Mac. Macs can add a hidden `._` copy beside some files. Copies named like `._case.json` would have been logged as cases that couldn't be read, hiding any real errors.
- **After:** files whose names start with `._` are skipped. They're counted in the end-of-run line as `._ (Mac metadata)`, and the first one is printed by name.
- **Effect on outputs:** no tables or columns changed. These files hold Mac metadata, not case data. `parse_errors.csv` no longer lists them.
- **Tested:** on the fake archive, 6 `._` files were skipped and counted, and the only entry left in `parse_errors.csv` was the deliberately broken case.

### 5. Year and court folders read in the right order
- **File:** `flatten_scales.py` (start of `flatten_case`)
- **Why:** the brief expected paths like `…/<year>/<court>/<case>.json`. Listing the real archive showed `cross_sectional/<court>/<yy>/<case>.json` (e.g. `cross_sectional/innd/17/2-17-cv-00211.json`), with the court first and a two-digit year. The old code would have put the court in `year_dir` and the year in `court_dir`.
- **After:** of the two folders just above each file, the one made only of digits becomes `year_dir` and the other becomes `court_dir`, whichever order they're in. If there's no year folder, `year_dir` is left empty.
- **Effect on outputs:** same columns. `year_dir` and `court_dir` now hold the right values. `year_dir` keeps the folder name as it is (`17`, not `2017`).
- **Tested:** on three fake layouts: `innd/17` → year 17, court innd; `2016/azd` → year 2016, court azd; `vid` with no year folder → year empty, court vid.

### 6. New: matching cause-of-action codes to US Code section headings
- **New files:** `match_us_code.py` (the script) and `closed_civil_by_cause_titlesection_usc.csv` (its output)
- **Input:** Josh's `closed_civil_by_cause_titlesection.csv`, made in R: counts of closed 2016–17 civil cases by `cause_title` and `cause_section`. Those two fields were derived by Josh in R from `cause`. They aren't in the Parquet tables.
- **Reference data:** the 43 title files the input needs (306 MB), downloaded from https://github.com/CourtGPT/us-code. That repository mirrors uscode.house.gov at **release point 119-100 (26 June 2026)**, so it is the *current* US Code, not the 2016–17 version. The files were kept in a temporary scratch folder, not in the project.
- **What it does:** adds the title name, the matched section number, the section heading, how the match was made, a status flag (Repealed, Transferred, Omitted, …) and a link to the section on uscode.house.gov. The matching rules are described at the top of `match_us_code.py`. In short:
  - It tries an exact match first.
  - It then drops trailing letters one at a time (`1983pr` → § 1983). A letter followed by a digit is read as a subsection (`227b3` → § 227, not § 227b).
  - Duplicate entries picked up from the repository's editorial notes, which have ALL-CAPS headings, are ignored when a real section exists.
- **Result:** 1,186 rows covering 512,572 cases. **96.4% of cases got a heading** (94.2% exact). 2.2% had no matching section in the current Code, 1.3% had no title, and 0.1% used placeholder codes such as `88:8888`.
- **Effect on the pipeline:** none. The scripts and Parquet tables are unchanged.
- **Tested:** spot-checked tricky cases by hand: `42:2000e2o` → § 2000e–2, `47:227b3` → § 227, `42:1973gg6` → § 1973gg–6 (Transferred), `28:1605A` → § 1605A. That check found and fixed the § 227b mistake.

### 7. New step: FJC Integrated Database (civil outcomes), linked to SCALES cases
- **Requested by Josh** after we found that the SCALES tables record whether and when a case closed, but not how.
- **New files:** `05_import_fjc.sh` (the step), `fjc_district_crosswalk.csv` (FJC district codes → SCALES court abbreviations, all 94 districts, typed from the FJC codebook). `config.sh` gained `FJC_URL` and `FJC_ZIP`.
- **Source:** the FJC's *Civil Cases Cumulative File* (`cv88on.zip`, 330 MB zipped, 2.0 GB of tab-separated text, 46 columns). It covers cases terminated from 1988 through June 30, 2026, plus cases pending at that date. From https://www.fjc.gov/research/idb. Codebook: *Civil Codebook 1988 Forward* (25 October 2023).
- **New outputs:**
  - `parquet/fjc_idb_civil.parquet`: **every row and column** of the FJC file, kept as text so codes like `3A` and `-8` aren't altered, plus `fjc_row` (the record's line number in the file).
  - `parquet/scales_fjc_link.parquet`: one row per (SCALES civil case, matching FJC record). It holds the FJC outcome fields (`DISP`, `JUDGMENT`, `NOJ`, `PROCPROG`, `AMTREC`, filing and termination dates, `ORIGIN`, `STATUSCD`, and more), `filedate_agrees`, `n_fjc_matches` and `fjc_rank`.
  - `profiles/fjc.link_summary.csv`, `fjc.link_by_court.csv`, `fjc.link_by_year.csv`, `fjc.scales_courts_not_in_crosswalk.csv` and `fjc.rejected_lines.csv`.
- **Matching rule:** court (via the crosswalk) + office + docket number. SCALES `ilnd;;1:16-cv-04871` matches FJC district 52, office 1, docket 1604871. When a case has several FJC records (e.g. it was reopened), `fjc_rank = 1` goes to the record whose filing date equals the SCALES filing date, then to terminated records over pending ones, then to the latest file year. All matches are kept, so the choice can be changed later.
- **The download is recorded** in `raw/download_manifest.txt` (size and checksum).
- **Effect on existing outputs:** none. Steps 00–04 and their tables are unchanged.
- **Tested** on a Mac with DuckDB 1.4.1 (Python package standing in for the command-line tool), using fake SCALES cases and a fake FJC file with the real header. It correctly handled:
  - a reopened case (two records, original ranked first)
  - the `3A` (Florida Middle) and `7-` (Alaska) district codes
  - an unmatched case
  - a criminal case (left out)
  - a name containing quote marks
  - a court missing from the crosswalk (reported)

  **Not yet run on the real file or on FarmShare.**

### 8. Event log removed from the pipeline
- **Why:** Josh won't be using the SCALES event log. It covers only N.D. Illinois (see `RUN_SUMMARY.md`).
- **Deleted:** `03_convert_eventlog.sh`.
- **Edited:**
  - `config.sh`: removed `EVENTLOG_FILE`.
  - `00_setup.sh`: checks only that the case archive is in place, and the disk-space note was updated.
  - `01_check_files.sh`: removed the event-log check and the unused `peek` helper. The manifest now lists only the case archive.
  - `04_profile.sh`: removed the event-log section (columns, samples, events per case, value counts, link to cases).
  - `run_all.sh`: runs 00, 01, 02 and 04.
  - `EXPLAINER.md`: event-log content removed, and step 05 added to the list of files.
  - `RUN_SUMMARY.md`: a note that the event-log results are historical.
- **Not changed:** `BRIEF_for_Claude_Code.md`, which is the original brief and is kept as written. Steps 02 and 05 never used the event log. The files already on FarmShare (`raw/event_log.csv`, `parquet/eventlog.parquet`, `profiles/eventlog.*`) were not touched. Josh can delete them to free space.
- **Effect on outputs:** a future run won't create `eventlog.parquet` or the `eventlog.*` reports. Nothing else changes.
- **Checked:** all scripts pass a bash syntax check, and none of them refers to the event log any more.

### 9. FJC import: repair malformed lines so every row is kept
- **Why:** the first real run of step 05 read 10,959,525 FJC rows but rejected 1,200 lines: 1,190 "too many columns" and 10 "invalid encoding". Rejected rows are left out of the Parquet file, which goes against the keep-everything rule. Checking the zip on FarmShare showed:
  - rows from Ohio Northern (district 47, filed 2005–2010) where a **tab inside a party name** split it into two columns and shifted every later field one place right
  - lines that **aren't UTF-8** (accented characters in Latin-1)

  `awk` counted 86 over-long rows where DuckDB rejected 1,190. The likely reason is that DuckDB also treats a stray carriage return inside a line as a line break.
- **New file:** `fix_fjc_text.py` (standard-library Python). It runs between `unzip` and DuckDB and, for each line:
  - rejoins split names: fields 1–21 and the last 23 are fixed, so PLT gets the first piece in between and DEF the rest, joined with spaces
  - reads non-UTF-8 lines as Latin-1
  - replaces stray carriage returns with a space
  - pads short rows with blanks

  It lists every changed line (line number and reason only) in `profiles/fjc.repaired_lines.csv`, and stops if the header doesn't have 46 columns.
- **Edited:** `05_import_fjc.sh`. Part A pipes the unzipped text through `fix_fjc_text.py`, and Part B tells DuckDB that lines end only at `\n`.
- **Effect on outputs:** `fjc_idb_civil.parquet` should now hold every row. In repaired rows the coded fields are in their correct columns. Party names that contained a tab come out with a space instead, and if the tab was in the plaintiff's name, part of it moves into DEF. New report: `fjc.repaired_lines.csv`.
- **Tested** on a Mac with fake lines modelled on the real problems: a split defendant like the real `"<tab>BUDZIK"` row, a row with tabs in both names, a Latin-1 name, a stray carriage return and a short row. All were read with 0 rejects, and the coded fields came out correct. **Not yet re-run on the real file.**

### 10. New: R code for missingness and consistency checks
- **New file:** `missing_data_check_code.txt`, R code to paste into RStudio. Nothing in the pipeline changes.
- **What it does:** it builds the same sample as `fee_search_code.txt` (closed 2016–17 civil cases, minus 28 USC 2241/2254/2255 and 42 USC 1983pr), joins the best FJC match (`fjc_rank = 1`), and reports:
  - **A.** how many cases have an FJC record
  - **B.** missing values in the FJC fields, using the codebook's rules. `-8` counts as missing, except in `IFP`, where it means "not IFP". `JUDGMENT` and `NOJ` count as not applicable unless the case ended in a judgment, `TRCLACT` unless a class action was alleged, and the termination date for pending cases.
  - **C.** missing values in every SCALES column: NULL, blank text or `[]`
  - **D.** agreement between SCALES and the FJC on nature of suit, jurisdiction, filing date and termination date (exact, and within 7 days for dates), with a check of the jurisdiction text-to-code mapping and the most common nature-of-suit disagreements
- **Scope, at Josh's request:** overall figures only. Nothing is broken down by court, case type or outcome.
- **Added the same day, at Josh's request: duplicate checks and removal** (section 0, built in steps 4–5).
  - **Same case number:** each case gets a `case_number_key` (court | office | year + 5-digit sequence, the key used for the FJC match). Rows sharing a key are reduced to one: the most docket entries, then the latest `download_timestamp`, then the first `ucid` alphabetically. This removes both the same `ucid` listed twice and the same case under two spellings of its `ucid`. A `ucid` that doesn't fit the usual pattern is its own key and is never merged.
  - **Shared FJC record:** if one FJC record is the best match for two cases, neither case gets FJC data, but both stay in the sample.
  - **Reporting:** `dup_report` gives the counts before and after, and `dup_examples` lists up to 20 duplicate groups.
  - **Effect:** sections A–D now run on the de-duplicated sample. The view previously called `analysis_cases` is now `analysis_cases_raw`, and `analysis_cases` is the de-duplicated version.
  - **Tested** on fake data: an exact duplicate row, two spellings of one case with different docket counts, two unusual IDs and two cases sharing an FJC record. All were handled as intended, with 0 duplicate rows left in the final table.
- **Tested:** every SQL statement was taken from the file as written and run with DuckDB 1.4.1 against fake tables using the real column names. The results matched hand-calculated values. Testing caught that DuckDB doesn't accept `UNPIVOT` written around a subquery, so the queries use the SQL-standard form (`FROM … UNPIVOT INCLUDE NULLS (val FOR field IN (…))`). **Not yet run on the real data.**

### 11. R code reorganised: one shared sample definition, plus a holdout step
- **Why:** the sample was defined separately in each `.txt` file, and the copies had already drifted apart (`fee_search_code.txt` didn't remove duplicates). Josh chose a shared setup file loaded by separate task files.
- **New folder `r/`:**
  - `00_sample.R`: the only place the sample is defined (closed 2016–17 civil cases, minus 28 USC 2241/2254/2255 and 42 USC 1983pr, duplicates removed, best FJC match joined). It creates the views `analysis_cases`, `analysis_fjc`, `train_cases` and `train_fjc`. It loads the holdout split if one exists, and warns if some sample cases aren't in it, which would mean the sample definition changed after the split was made.
  - `01_data_checks.R`: the duplicate, missingness and consistency checks from `missing_data_check_code.txt`, unchanged. They run on the whole sample, since they're data-quality checks.
  - `02_fee_search.R`: the fee search from `fee_search_code.txt`. It now uses the de-duplicated sample, and once the holdout exists it searches **training cases only**.
  - `03_holdout.R`: **new.** It draws a simple random 20% holdout once (seed 226, IDs sorted in a fixed order first so the same seed always gives the same split) and saves it to `~/scales_project/holdout_split.csv`, with a README recording when and how. It refuses to run if the file already exists.
- **Also fixed:** `00_sample.R` connects with `duckdb(shared_home = FALSE)` when the package supports it. Newer duckdb versions otherwise stop in RStudio to ask where to keep their files, and that question is probably what swallowed a pasted line earlier ("Unrecognized response").
- **Removed:** `fee_search_code.txt` and `missing_data_check_code.txt`, both replaced by `r/`.
- **Updated:** `EXPLAINER.md`, which now lists the R files.
- **Tested** on a Mac with R 4.6.1 and the duckdb R package 1.5.6, on fake data, running all four files in the real order:
  - the checks matched the earlier test
  - the fee search before the split found all three fee entries and skipped a "filing fee" entry
  - the split was saved with its README
  - the fee search after the split left out the holdout case
  - a second `03_holdout.R` stopped without changing the file
  - running `00_sample.R` twice reused the connection

  **Not yet run on FarmShare.**

### 12. Fix: "not applicable" could hide real values; new class-action table
- **File:** `r/01_data_checks.R`
- **The bug (mine, from change 10):** section B marked `TRCLACT` as *not applicable* whenever `CLASSACT` ≠ 1, and `JUDGMENT`/`NOJ` whenever the case didn't end in a judgment, **even when the field had a value**. Inconsistent records, such as a certification ruling with no class allegation recorded, were therefore hidden instead of counted. Found while Josh was looking into class-action discrepancies.
- **Fix:** a field now counts as *not applicable* only when it is also empty (`-8`, blank, or `0` for `JUDGMENT`/`NOJ`). If it has a value, it counts as present.
- **New table `class_action_codes`** (section D): every `CLASSACT` × `TRCLACT` combination among matched cases, with a plain-language reading. The readings are: alleged and certified, alleged and denied, alleged with no ruling recorded, **inconsistent** (ruling recorded but no allegation), not a class action, or **undocumented code**.
- **Tested** in R on 7 fake cases covering every combination. The counts and percentages matched hand calculations, and the inconsistent and undocumented cases now appear.

### 13. Duplicate reports saved as CSV files
- **File:** `r/01_data_checks.R`, at Josh's request.
- **Change:** section 0 now always writes three CSV files to `~/scales_project/checks/` (the folder is created if needed):
  - `duplicates_summary.csv`: the `dup_report` counts
  - `duplicates_all_groups.csv`: **every** duplicate group, not just the 20 shown on screen, with a `kept` column marking the row that stayed in the sample
  - `duplicates_shared_fjc_records.csv`: FJC records that were the best match for more than one case, whose FJC data was blanked
- The optional, commented-out `write.csv` lines for the other tables now point to the same `checks/` folder, and one was added for `class_action_codes`.
- **Tested** in R on fake data with duplicates (all rows listed, the right copy marked as kept) and without (the files are written with headings only).

### 14. Fee search: requests separated from rulings
- **File:** `r/02_fee_search.R`, rewritten at Josh's request.
- **Why:** a ruling usually repeats the request's name ("ORDER granting [45] MOTION for Attorney Fees"), and so do responses and supporting memoranda, so a keyword match can't tell them apart.
- **How:** each fee-related entry is classified by the document type it **starts with**, checked in a fixed order: `recommendation`, `ruling` (an order type plus grant/deny/award/moot, or a Judgment), `order_other`, `response_or_support`, `stipulation`, `request` (a motion/petition/application *for* fees, excluding extension and leave-to-file motions), `other_motion`, `possible_ruling` and `other_mention`. Rulings are linked to the request they decide through the docket number they cite (`[45]`), matched to the entry number `ind`.
- **Which cases (Josh's question about the holdout):**
  - `fee_request_cases` (requests only) covers the **whole sample** and is saved to `~/scales_project/fee_request_cases.csv`. Finding fee requests can define the population, and that should happen before the holdout is drawn.
  - `fee_entries` and `fee_cases`, which include rulings (a likely outcome), cover **training cases only** once the split exists. Before then they cover the whole sample, with a printed warning.
- **New outputs:** `fee_cases`, one row per case with request and ruling counts and dates, and `fee_request_cases.csv`.
- **Tested** in R on 17 fake docket entries written in typical wording, including rulings, a response and a memorandum that repeat the motion name, a scheduling order, an "entered and continued" minute entry, an extension motion, a magistrate's recommendation, a judgment, a stipulation and a filing-fee entry. All 16 fee entries were classified as expected and the filing-fee entry was excluded. Rulings citing a request were linked, and after the split the ruling details covered training cases only. **Not yet run on real docket text**, where the wording will vary more.

### 15. Three populations: all cases, fee-request cases, fee-shifting cases
- **Requested by Josh** after discussing that fee requests come mostly from parties who have won, so restricting to them selects on part of the outcome. He wants to be able to compare that population with all cases and with a population he defines by fee-shifting causes of action.
- **Design:** `r/00_sample.R` stays the single definition of the **base sample**. A `population` setting, chosen before sourcing any script (default `"all"`), then restricts it:
  - `"all"`: the whole base sample
  - `"fee_requests"`: base-sample cases listed in `fee_request_cases.csv`, which `02_fee_search.R` creates (run it once with population `"all"`)
  - `"fee_shifting"`: base-sample cases matching **any** row of the new `r/fee_shifting_codes.csv`, which Josh fills in. Cause codes can be exact (`42:1983`), the section followed only by letters (`42:1983+`, catching PACER tags such as `1983cv`), or "starts with" (`42:121*`). Nature-of-suit rows (`nos,440`) match the 3-digit code in SCALES `nature_suit`. The template has common fee-shifting statutes as **commented-out examples only**. Nothing is included until Josh adds rows.
- **Each population has its own holdout split:** `~/scales_project/holdout_split_<population>.csv`, with a README recording the population and, for `"fee_shifting"`, the codes used. An existing `holdout_split.csv` is treated as the `"all"` split.
- **Other changes:**
  - `all_cases` is the new name of the de-duplicated base sample, and `analysis_cases` is now the chosen population.
  - The duplicate reports in `01_data_checks.R` describe the base sample, so they are the same for every population. The optional CSV names include the population.
  - `02_fee_search.R` always finds requests across the whole base sample. Its ruling outputs follow the chosen population and its holdout.
  - The shared-FJC-record check runs on the base sample, so a record shared with a case outside the population still counts as ambiguous.
  - `EXPLAINER.md` was updated.
- **Tested** in R on fake data with 8 cases of varied causes and fee requests in some dockets:
  - population `"all"`: requests found, and the "each side bears its own fees" order ignored
  - `"fee_requests"`: exactly the cases with a request, with its own split file
  - `"fee_shifting"`: stops while the codes file has only examples. Exact, letters-only and prefix codes matched as intended, including a leading zero, upper-case letters, a nature-of-suit-only list and a case with no cause. A malformed code stops with a clear message.
  - the data checks still ran

### 16. New: one case as a readable markdown page
- **New file:** `r/04_random_case.R`, at Josh's request.
- **What it does:** picks one case from the merged SCALES + FJC table, at random or by `case_ucid`, with `case_seed` to repeat a draw. It writes `~/scales_project/case_views/<ucid>.md`, containing:
  - the key SCALES fields
  - the FJC outcome codes with their meanings from the FJC codebook (`ORIGIN`, `JURIS`, `PROCPROG`, `DISP`, `NOJ`, `JUDGMENT`, `CLASSACT`, `TRCLACT`, `PROSE`, `IFP`, `STATUSCD`), with `-8` shown as "missing / not recorded" and unknown codes flagged
  - every other non-empty SCALES field
  - the docket, cut to the first and last entries when it's long (`max_entries`, default 60)

  The file opens in RStudio.
- **Which cases:** for the chosen population, **training cases only once its holdout exists**. Josh's tweak: `case_pool <- "1983pr"` or `"habeas"` shows a case **excluded from every population** instead, taken from the closed 2016–17 civil cases before duplicate removal with its best FJC match, so he can see what was dropped without touching any sample or holdout.
- **Tested** in R on fake data:
  - the 1983pr and habeas pools returned only those cases
  - the sample pool never returned an excluded case over eight seeds
  - the same seed gave the same case, and a 1983pr case requested from the sample pool was refused
  - long dockets were shortened, and pipes and line breaks in docket text didn't break the page

  Testing also caught an R syntax error (an `else` at the start of a line), which was fixed.
- **Fix after Josh's first run:** the page now opens automatically only in RStudio. In R in a terminal, `file.edit()` would have started a text editor such as `vi`, so the script just prints the path to read with `less`. (His run had actually failed for a different reason: FarmShare still had the pre-change-15 `00_sample.R`, which doesn't define `population`.)
- **Also:** Claude's test copies of DuckDB (Python 1.4.1, R 1.5.6) now live in `~/.cache/scales_setup_test`, outside the temporary folder macOS keeps clearing and outside Dropbox. They're test tools only, with no data, and are safe to delete.
- **Done later (see change 17):** adding `04_random_case.R` to `EXPLAINER.md`. It was delayed because Dropbox had made that file online-only.

### 17. EXPLAINER.md brought up to date
- **Why:** Josh asked once the Dropbox folder was available offline again. The guide was out of date in several places.
- **Changes:**
  - The two FJC tables are added to section 1.
  - The privacy note now says contact details **are** kept (`KEEP_CONTACT_INFO="yes"`). It used to say they were left out.
  - Section 3 lists every file, grouped as data-building, `r/` and other, including `fix_fjc_text.py`, `match_us_code.py`, `04_random_case.R`, `CHANGES.md` and `RUN_SUMMARY.md`.
  - Section 4 lists the new FJC and R outputs and gives the answer to the year-count question.
  - Section 5 adds step 05 (FJC), the R workflow and practical tips: tcsh, prompts, two Terminal windows, passwords, Dropbox online-only files.
  - Section 6 adds analysis cautions: per-population holdouts, fee-request selection, closed-cases-only sampling, FJC code quirks, one cause per case, MDL dockets.
  - Section 7 now gives the testing status.
- No scripts changed.

### 18. New: count of un-terminated cases
- **New file:** `r/05_open_cases.R`, at Josh's request.
- **What it does:** looks at **all** cases in `cases.parquet`, not just the sample, which keeps closed cases only. A case counts as un-terminated if `case_status` isn't "closed", ignoring capitals and spaces, with blanks counting as not closed. It reports:
  - closed vs not closed by case type and year (2016, 2017, other), with totals
  - cases where `case_status` and the termination date disagree
  - every `case_status` value
  - for open 2016–17 civil cases, whether the FJC file (to mid-2026) shows them terminated later, and in which year, or still pending, or has no record

  This measures the size of the closed-cases-only restriction. Nothing is broken down by court or outcome. Four CSV files are saved to `~/scales_project/checks/`.
- **Tested** in R on 11 fake cases, including mixed-case and blank statuses, a closed case with no date, an open case with a date, criminal cases, an "other year" case, and open civil cases that later closed, are still pending, or have no FJC record. All counts matched.
- **Also updated:** `EXPLAINER.md` lists the new file and its outputs.

### 19. Project data set defined: open cases now included
- **Josh's decision:** the data set is civil cases filed in 2016 and 2017, excluding habeas cases and cases marked 1983pr. **This is a change: the sample previously included only closed cases.** "Filed in 2016 and 2017" stays defined by the year in the case number (`year_dir`), as Josh chose, which is how SCALES built the data.
- **`r/00_sample.R`:**
  - removed the `case_status = 'closed'` filter
  - renamed the first view from `closed_civil` to `civil_cases`
  - added `case_closed` (TRUE if SCALES recorded the case as closed at collection, ignoring capitals; blanks count as not closed)
- **Other R files:** `04_random_case.R` uses `civil_cases` for the excluded-case pools and shows `case_closed` on the page. Descriptions were updated in `03_holdout.R` (README text) and `05_open_cases.R`.
- **`EXPLAINER.md`:**
  - Josh's definition is at the top, with a note on how the code implements it
  - the `00_sample.R` row is updated
  - the closed-cases caution is replaced by one on open (censored) cases, pointing to the FJC end dates and `05_open_cases.R`
- **Consequences for files already on FarmShare:**
  - `fee_request_cases.csv` was built from the closed-only sample. Re-run `02_fee_search.R` with population `"all"` to include open cases.
  - Any holdout split made before this change no longer matches its population. `00_sample.R` warns about this. Delete those `holdout_split_*.csv` files and redraw them with `03_holdout.R`.
- **Tested** in R on fake data: the base sample kept all eight 2016–17 civil cases, open and closed, and dropped the 2015 and criminal cases. `case_closed` was correct for "closed", "open", "Open" and a blank status. `01_data_checks.R`, `04_random_case.R` and `05_open_cases.R` all ran. In the termination-date consistency check, open cases that the FJC shows ending later appear as "FJC only", which is expected.

### 20. Dependent variable: duration, capped, with an overlong marker
- **Josh's decision:** the dependent variable is case duration. Any case longer than the time from **30 Dec 2017** to the **last FJC update date** is marked "longer than [that number of days]".
- **`r/00_sample.R`:**
  - New settings: `duration_cap_start` = 2017-12-30, and `fjc_data_through` = 2026-06-30, the FJC file's stated coverage ("cases terminated … through June 30, 2026", from its download page). `duration_cap_days` = **3,104**.
  - New columns in `analysis_fjc` and `train_fjc`:
    - `start_date`: SCALES filing date, or the FJC's if SCALES has none
    - `end_date`: the SCALES termination date if the case was closed at collection, otherwise the FJC termination date if it ended by mid-2026
    - `end_date_source`
    - `duration_days`: uncapped
    - **`duration_capped_days`:** the dependent variable. The days, or 3,104 if overlong.
    - **`is_overlong`**
    - `duration_status`: `ended`, `longer_than_cap`, `unknown_end`, `pending_short_followup`, `no_filing_date` or `end_before_start`
  - A case still pending in the FJC file is overlong if it has been followed for at least the cap.
- **`r/01_data_checks.R`:** new section E, `duration_coverage`, counting cases by `duration_status` and end-date source (coverage only, no duration statistics). Also `fjc_dates_check`, which confirms no FJC termination date is later than `fjc_data_through`.
- **`r/04_random_case.R`:** the case page shows duration status, capped duration and end-date source.
- **`EXPLAINER.md`:** the dependent variable is described at the top. The open-cases caution now points to it.
- **Tested** in R on 8 fake cases, one per scenario: ended in SCALES; open but ended in the FJC (1,855 days, matching a hand calculation); ended after the cap; still pending; open with no FJC record; missing SCALES filing date; end before start; and filed 31 Dec 2017 and still pending. All were classified as designed.
- **Noted for Josh:** with a 30 Dec start, a case filed on 31 Dec 2017 that is still pending has been followed one day less than the cap, so it gets `pending_short_followup` and no value. Starting on 31 Dec 2017 (cap 3,103) would avoid that. Left at Josh's 30 Dec date pending his decision.

### 21. New: covariate spreadsheet
- **New file:** `covariates.xlsx`, at Josh's request.
- **Covariates sheet:** one row for each of the 86 columns in `analysis_fjc` / `train_fjc` (checked against `flatten_scales.py`, the derived fields in `00_sample.R`, the FJC link and the duration fields: none missing, none extra). Each row has a group, a description, **continuous / categorical** (also binary, date, text, ID), **known at filing?** (Yes / Partly / No / n/a), and notes on leakage, coding and missingness. Column A is a **Use? (Yes / Maybe / No)** drop-down for Josh, with counts at the top.
- **Not yet joined sheet:** 19 variables that exist in the data but aren't in the merged table: FJC fields such as `DEMANDED`, `CIRCUIT`, `RESIDENC` and `COUNTY`, and features that could be built from parties, counsel or early docket entries.
- **Legend sheet:** how to use it, and what the type and filing-time categories mean.
- **Formatting:** rows that aren't known at filing (which would leak duration) are shaded red, and dependent-variable rows blue.
- The "known at filing" judgments are Claude's reading of the data and codebook, for Josh to check. The only formulas are the two `COUNTIF` counts. LibreOffice wasn't available to recalculate them, so Excel calculates them on opening.

### 22. Covariate spreadsheet: questions on Josh's choices, and an amicus variable
- **Josh filled in** `covariates.xlsx`: Use? marks plus JR Notes (column I on Covariates, column H on Not yet joined).
- **Claude added** a "Claude: needs clarifying" column (J on Covariates, I on Not yet joined), with the row's variable cell highlighted orange, for 18 items:
  - unclear treatment: `case_name`, `judge`, `referred_judges_json`, `cause_section`, `is_multi`, `lead_case_id`, `CIRCUIT`, `RESIDENC`, `COUNTY`, government party, firm size, the `.org` email flag, the TRO/PI window
  - possible leakage in a Yes or Maybe choice: `n_counsel`, `referred_judges_json`, `is_multi`, `lead_case_id`
  - unmarked rows: `summary_presiding`, `PLT / DEF`
  - one assumption to confirm: case-number parity

  None of Josh's entries were changed (checked cell by cell against a backup).
- **New row (Josh's request):** "amicus brief filed" on Not yet joined, marked Yes. Binary, not known at filing. To be built from docket text and party roles containing "amicus". The note explains the leakage (longer cases have more time to attract amici), with a question on how to handle it. The drop-down and Yes/Maybe counts now include the new row.

### 23. Covariates built, as specified in covariates.xlsx
- **Josh's specifications** (JR notes and answers in `covariates.xlsx`, plus decisions in chat):
  - **Case-number parity:** odd/even of the last digit of the sequence (courts and judges sometimes split work by odd/even).
  - **Filing month and weekday.**
  - **Judge:** grouped, with judges with fewer than 20 training cases as "other". Plus **senior judge at filing**, from the FJC directory.
  - **Referral:** yes/no, despite leakage.
  - **Cause:** title/section pairs with at least 100 training cases, otherwise "title:other".
  - **Related case:** yes/no.
  - **Consolidation:** `is_multi` yes/no, plus lead/member.
  - **`n_counsel`:** kept, despite leakage.
  - **Circuit:** kept, as an alternative to court.
  - **Diversity residence:** the plaintiff–defendant pair, plus "not diversity".
  - **County:** urban/suburban/rural/out of state/non-US, using the **2013** NCHS scheme with **only large central metro counted as urban**.
  - **First plaintiff and defendant entity types; party counts.**
  - **Plaintiff firm:** one **4-level** variable by number of cases (1–10, 11–20, 21–50, over 50).
  - **Defendant firm:** **BCG headcount rank in buckets of 20.**
  - **`.org` attorney:** plaintiff side only.
  - **TRO/PI motion:** within **60 days** of filing.
  - **Amicus:** any time, despite leakage.
  - Dropped as redundant: `case_name`, `PLT/DEF`, government party.
- **New `reference/` folder:** lookup tables built by `reference/build_reference.py`, with sources and caveats in `reference/README.md`. The FJC Article III judge directory (1,081 district judgeships active in 2016–17, 91 courts); the NCHS 2013 county codes (3,149 counties) with Josh's mapping; and the BCG firm list (188 firms, 183 with headcount), kept as firm name and headcount only, ranked by headcount, with 2016–17 names added for later mergers (e.g. Troutman Sanders → Troutman Pepper Locke).
- **New `r/06_build_features.R`:** run once. It builds the case-level covariates for all 2016–17 civil cases into `parquet/case_features.parquet`, and writes `checks/features_report_*.csv` covering coverage, judge, county and firm matches, and the top plaintiff firms.
  - Judges are matched by name within court (handling accents, multi-word and hyphenated surnames). Magistrate judges are flagged separately.
  - Entity types are guessed from party names using keyword rules.
  - Firm names are cleaned. "&" and "and" are dropped for large-firm matching, and entity endings are also dropped for counting, so "Mid Firm P.C." and "Mid Firm PC" count as one firm. "Steptoe & Johnson PLLC" is deliberately not matched to Steptoe LLP.
- **`r/00_sample.R`:** joins `case_features.parquet` when it exists. Adds `filing_month` and `filing_weekday`, and the training-based `judge_group` and `cause_group`, whose thresholds use the population's **training** cases once its holdout exists, and all its cases before that.
- **`covariates.xlsx`:** a "Built as" column names each resulting variable, and answered questions are now green. None of Josh's entries were changed (checked against a backup).
- **Tested** in R on fake data with real N.D. Illinois judge names (senior before and after the senior-status date, an accent, a two-word and a hyphenated surname, a magistrate, an unknown judge), real county FIPS codes, firms under 2016 and current names, and look-alike firm names. Also 60 filler cases for the firm-size buckets, and docket entries testing the 60-day TRO window and amicus wording. Testing found and fixed two firm-matching bugs: "&" stopped Kirkland & Ellis matching, and "P.C." vs "PC" split one firm into two. **Not yet run on the real data.**
- **To review on the real data:** the judge match rate, the county match rate (this checks the assumption that FJC county codes are FIPS codes), the large-firm matches, and a sample of entity types.

### 24. Holdout split fingerprint check
- **Josh's request:** make sure the split stays the same across FarmShare sessions.
- **`r/03_holdout.R`:** when it makes a split, it also writes `holdout_split_<population>.md5`, holding the file's MD5 checksum and when it was recorded.
- **`r/00_sample.R`:** every session, it compares the split file with its fingerprint. If they differ, it **stops**, loads nothing, and explains how to restore the file or record a deliberate redraw. A split made before this check (no `.md5` yet) is fingerprinted the first time it's loaded. Redrawing on purpose now means deleting both the `.csv` and the `.md5`.
- **`EXPLAINER.md`:** describes the fingerprint and the habits that protect the split (check the printed counts, make it read-only, keep a backup, don't change the population afterwards).
- **Answered (no change):** `config.sh` holds only the data-building settings. The R settings are `population`, set before `source()`; the holdout share and seed in `03_holdout.R`; the duration cap in `00_sample.R`; the thresholds in `00_sample.R`; and `fee_shifting_codes.csv`. A single `r/settings.R` was offered.
- **Tested** in R on fake data: making a split wrote the fingerprint; an unchanged file loaded; an altered file was refused with the message; restoring the backup loaded again; and a split with no fingerprint was fingerprinted on its first load and loaded normally afterwards.

### 25. Warning when the covariates are out of date; fee work parked
- **Stale-features check (Josh's request):**
  - **`r/06_build_features.R`** now writes `parquet/case_features_inputs.csv` when it finishes. It records what the features were built from: size and modification time for the six data tables (`cases`, `parties`, `counsel`, `docket_entries`, `fjc_idb_civil`, `scales_fjc_link`), and an MD5 checksum for the three reference tables, the court crosswalk and the script itself. Checksums are used for the small files so that re-copying an unchanged file with `scp` isn't taken as a change.
  - **`r/00_sample.R`** compares the current files with that record each session. If anything has changed, it warns: "case_features.parquet may be OUT OF DATE", naming the files. Features built before this check give a one-time warning until 06 is re-run.
  - **For the version without this check,** a manual alternative is to list inputs newer than the features file with `find … -newer case_features.parquet`.
- **Also fixed:** `06_build_features.R` now converts `case_id`, `judge`, `lead_case_id` and the JSON list columns to text when it reads the cases, so a column that is entirely blank can't cause a type error.
- **Tested** in R on fake data: no warning right after a build; no warning when a reference file was re-copied unchanged; a warning naming `counsel.parquet` after it was rebuilt; a warning naming `large_firms_bcg_2026.csv` after it was edited; a one-time warning when the record was missing.
- **Fee work parked (Josh's decision):** `r/02_fee_search.R`, the `"fee_requests"` and `"fee_shifting"` populations and `fee_shifting_codes.csv` are kept and still work, but are no longer part of the current project. `EXPLAINER.md` labels them "Parked" and its R workflow no longer includes them. `02_fee_search.R` has a note saying so at the top. No code was removed.

### 26. New: pre-split check report
- **New file:** `r/07_presplit_checks.R`, at Josh's request, including a check of removed and transferred cases, which Josh suspected are part of what `is_multi` captures.
- **What it reports,** as PASS / FLAG / INFO / OPEN lines, with tables in `checks/presplit_*.csv` and the report in `presplit_report.txt`:
  1. sample size, open vs closed, and the year split
  2. duplicates
  3. covariates: built and up to date; missing for over 10%; judge match rate; county codes not found in the FIPS list; large-firm match rate
  4. duration coverage, and no FJC termination dates after the cap date
  5. related cases: number of MDL cases and MDLs, share held by the 10 largest, `is_multi` and lead-case counts and how they overlap
  6. how cases arrived (FJC `ORIGIN`: original, removed, transferred in, MDL in or originating, reopened) cross-tabulated with `is_multi`, `is_mdl`, lead case and listed other courts; agreement between SCALES `is_mdl` and FJC `ORIGIN` 6/13; and cases that **ended** by transfer or remand (`DISP` 0, 1, 10, 11), **overall counts only**, because `DISP` is an outcome and isn't compared with any covariate before the split
  7. decisions still open: the cap start date, how to split given related cases, and how to treat transferred or remanded cases and cases without a duration
  8. R and DuckDB versions and `sessionInfo()`, saved for the write-up
- **Thresholds for FLAG:** any duplicates left; covariates missing or out of date; more than 10% of a covariate missing; more than 10% of judges unmatched; more than 5% of county codes unmatched; more than 5% of cases without a duration; MDL cases over 5% of the sample; SCALES/FJC MDL agreement under 80%.
- **Tested** in R on 100 fake cases (40 original, 20 removed with half flagged `is_multi`, 10 transferred in, 20 MDL transfers in, 5 MDL filed directly, 5 MDL originating, one with no FJC record, and some ending by remand or transfer). Every count matched the design. It also ran correctly before the covariates were built, flagging them and running the other checks.
- **`EXPLAINER.md`:** lists the script and adds it to the R workflow before `03_holdout.R`.

### 27. Check scripts merged; R scripts renumbered in the order they're run
- **Josh's request:** merge the check scripts (including the open-cases script), number the scripts in sequence, and give the parked fee script 99.
- **New numbering** (`r/` folder; the bash data-building scripts 00–05 keep their numbers):

  | Now | Was |
  |---|---|
  | `00_sample.R` | unchanged |
  | `01_build_features.R` | `06_build_features.R` |
  | `02_data_checks.R` | **merged** from `01_data_checks.R` + `05_open_cases.R` + `07_presplit_checks.R` |
  | `03_holdout.R` | unchanged |
  | `04_random_case.R` | unchanged |
  | `99_fee_search.R` | `02_fee_search.R` (parked) |

- **`02_data_checks.R`:** **Part 1** is the PASS / FLAG / INFO / OPEN summary (the former 07). **Part 2** is the detailed tables (the former 01). **Part 3** is the open-case counts across all cases (the former 05). The setup is done once at the top; the content of each check is unchanged. Output files keep their names (`presplit_*`, `duplicates_*`, `open_*`).
- **References updated** in `00_sample.R` (including the stale-features record, which now lists `01_build_features.R`), `01_build_features.R`, `99_fee_search.R`, `reference/README.md` and `EXPLAINER.md`. Earlier entries in this log use the old names, as they were at the time.
- **On FarmShare:** delete the old files (`01_data_checks.R`, `02_fee_search.R`, `05_open_cases.R`, `06_build_features.R`, `07_presplit_checks.R`) so they aren't run by mistake. If features were already built, the first session will show a one-time "out of date" warning because the builder's name changed. Re-run `01_build_features.R`.
- **Tested** in R on fake data, in workflow order: every R file parses; `00` → `01` (features built, input record names the new builder) → `02` (all three parts ran and saved their files) → `03` (split and fingerprint) → `04` (case page) → `99` (still runs).

### 28. "Unassigned" as a judge category
- **Josh's request:** after the data checks showed judge entries reading "Judge Unassigned", make **unassigned** its own judge category.
- **`r/00_sample.R`:** new setting `unassigned_pattern` (unassigned / not assigned / no judge assigned / judge not yet assigned, ignoring capitals). In `judge_group`, **"unassigned"** and **"(no judge listed)"** (blank) are now always their own categories, whatever their training count. They're no longer grouped into "other" or split by court.
- **`r/01_build_features.R`:** `senior_judge_at_filing` gains an **"unassigned"** value; these cases were previously "not matched".
- **`r/02_data_checks.R`:** the judge match rate now counts only cases with an assigned judge, and a new INFO line reports the number of unassigned cases.
- **Leakage note (told to Josh):** every case is unassigned at the moment of filing. A case still shows "unassigned" in SCALES because it **ended before a judge was assigned** (e.g. quickly dismissed, remanded, transferred or consolidated). So the category partly reflects the outcome and will predict short durations for that reason. Treat it like the other knowingly leaky variables: report it, or compare models with and without it.
- **Tested** in R on fake data: "Judge Unassigned" and "Not Assigned" became "unassigned" in both variables and stayed their own category despite few cases; a blank judge became "(no judge listed)"; a magistrate with one case went to "other"; and the match rate left unassigned cases out.

### 29. Judge matching fixed, after reviewing the unmatched judges
- **Prompted by** Josh's download of `features_report_judges_not_matched.csv` from the real run (top 40 unmatched names). They fell into five groups, each now handled:
  1. **Accented names** (Juan R. **Sánchez**, E.D. Pa.): he was in the directory, but under a plain-ASCII locale, as FarmShare's R may use, R dropped the "á" instead of converting it ("snchez"). Names are now read and converted as UTF-8 explicitly. *Tested under `LANG=C`.*
  2. **Judges appointed after 2017** (e.g. Michael L. Brown, Doughty, Scholer, Noreika, Albright, Ashe, Self): the directory only covered judgeships active in 2016–17, but **SCALES's judge field is the judge at collection (2020–21)**. The directory is rebuilt for **2016–2021** (`reference/fjc_district_judges.csv`, 1,279 judgeships; `build_reference.py` was restructured so each table can be rebuilt alone). A judge commissioned after the filing date is labelled **"appointed after filing"**: the case was reassigned during its life, which partly reflects duration (leakage).
  3. **Visiting judges** (David A. Ezra of D. Haw. in W.D. Tex.; Barbara Rothstein of W.D. Wash. in W.D. Pa.; William G. Young of D. Mass. in D.P.R.): if there's no match in the case's court, a unique match in another court is used. New column `judge_visiting`.
  4. **Magistrate judges named without "Magistrate"** (N.D. Ill.: Finnegan, Cox, Gilbert, Valdez, Kim; W.D. Ark.: Bryant, Wiedemann, Ford; W.D. Wash.: Theiler, Tsuchida, Donohue, Christel; D. Idaho: Dale): these are now recognised from each court's magistrate surnames, learned from SCALES referral lists (`referred_judges_json`) and "Magistrate Judge …" names. Judges who were magistrates at filing and later became district judges (Rowland, Iain Johnston) count as **magistrate**, not "appointed after filing".
  5. **Territorial courts** (Tydingco-Gatewood, Guam; Gomez, Virgin Islands): **"territorial court"**.
- **`senior_judge_at_filing` values now:** senior / active / appointed after filing / magistrate / unassigned / territorial court / not matched.
- **`r/02_data_checks.R`:** the judge summary reports each group, with a leakage note for "unassigned" and "appointed after filing".
- **Caveat (told to Josh):** `judge_group` in `00_sample.R` also uses the judge at collection, so it carries the same reassignment issue.
- **Tested** in R on 18 fake cases using the real names above as SCALES writes them, plus referral lists naming the magistrates. Every name was classified as expected, including Sánchez under a plain-ASCII locale, where the old method produced "snchez".

### 30. Leakage warnings collected in one place
- **Josh asked** whether the leakage warnings were clearly marked anywhere. They weren't in one place: they were spread across `covariates.xlsx` ("Known at filing?"), several entries in this log, and parts of the explainer.
- **New section 7 in `EXPLAINER.md`, "Leakage warnings: read before choosing covariates",** in four parts:
  - **A. Never use:** the outcome and its parts, and variables that grow with the case.
  - **B. Kept by Josh's choice, knowingly leaky:** "unassigned" and "appointed after filing" judges, `judge_group`, `n_counsel`, `any_referral`, consolidation, `amicus`. Report them and compare models with and without them.
  - **C. Mostly known at filing but recorded later:** party and counsel fields, `PROSE`/`IFP`, `is_mdl`, `jury_demand`, related cases, the TRO window, and filing-date features that also pick up collection timing and COVID.
  - **D. Leakage from the set-up:** related cases on both sides of the split, training-only summaries, and choosing settings by looking at the holdout.
- **Other edits:** the note at the top of the explainer points to the new section; "What was tested" is now section 8.

### 31. is_multi dropped; consolidation, MDL and transfers redefined
- **What the data checks showed:** `is_multi` covers 153,848 cases (32%). It's flagged for 68% of removed cases, 86% of transferred-in cases and 90–99% of MDL cases, and it travels with "other courts listed" (removals and transfers) and with lead cases (consolidation and MDL). It means **"the docket refers to another case number"**, not "consolidated".
- **Josh's decisions:**
  1. **Drop `is_multi` as a covariate.** `is_consolidated` now means **has a lead case**. `consolidation_role` (lead / member / not consolidated) is built from SCALES `lead_case_id` alone: *member* if it names a different case, *lead* if another case in the same court names this one as its lead. The arrival route stays in FJC `ORIGIN`.
  2. **MDL from either source:** new covariate **`mdl_any`** = SCALES `is_mdl` OR FJC `ORIGIN` 6/13. SCALES and FJC agreed on 50,566 cases. The 21,815 SCALES-only cases were almost all FJC "original filings", most likely because FJC code 13 (MDL originating here) only began on 1 July 2016. There were 5,442 FJC-only cases. Use `mdl_any` for grouping the split.
  3. **Transfers out are censored:** cases with FJC `DISP` 0 (transferred to another district) or 10 (MDL transfer out) get `duration_status = 'transferred_out'`, with duration = days until the transfer. New column **`event_observed`**: TRUE only if the case ended in this court within the cap, for `Surv(duration_capped_days, event_observed)`. Remands (`DISP` 1 and 11) stay as ordinary endings. `DISP` is used only to define the dependent variable, never as a covariate.
- **Files changed:**
  - `r/01_build_features.R`: consolidation and `mdl_any`.
  - `r/00_sample.R`: `transferred_out`, `event_observed`.
  - `r/02_data_checks.R`: MDL counts use `mdl_any`; censoring counts added; the transfer decision is removed from the open list.
  - `EXPLAINER.md`: dependent-variable note and leakage section.
  - `covariates.xlsx`: "Built as" updated.
- **Tested** in R on 100 fake cases: removed and transferred cases flagged `is_multi` came out "not consolidated" (the old rule would have called them leads); leads and members were found from lead-case links; `mdl_any` picked up an FJC-only MDL case; the 4 transfers out were censored with their time until transfer; remands stayed as endings.

### 32. Cap start date settled; cases without a duration left out
- **The data checks showed** 401 cases with no duration value: 398 `unknown_end` (open at collection, no FJC record), 2 `end_before_start` (date errors) and 1 `pending_short_followup`. That's about 0.08% of the sample.
- **Josh's decisions:**
  - **Cap start moved to 31 Dec 2017** (`duration_cap_start` in `r/00_sample.R`), so the cap is now **3,103 days** (31 Dec 2017 → 30 Jun 2026). The case filed 31 Dec 2017 and still pending is now simply overlong, and no 2017 filing lacks enough follow-up.
  - **Cases without a duration value are left out** of the duration analysis. Censoring the `unknown_end` cases at the SCALES collection date was offered and not chosen. No code change was needed, since these cases already have no value.
- **`r/02_data_checks.R`:** the cap line is now PASS/FLAG (FLAG only if any case is followed for less than the cap), and the "no duration value" item is no longer open.
- **Also updated:** `EXPLAINER.md` (the dependent-variable note) and `covariates.xlsx` (cap length in two descriptions).
- **Checked** in R that the cap is 3,103 days, and that a case filed 31 Dec 2017 and still pending becomes `longer_than_cap`.

### 33. Missing values in covariates labelled, not blank
- **What the data checks showed** (`presplit_covariate_missing.csv`, `features_report_coverage.csv`; run before changes 28–32, all 2016–17 civil cases): no built covariate was missing for more than 1.7%, and each gap had a clear cause.
  - **No FJC record:** 9,554 cases, missing every FJC-based field.
  - **Blank judge:** 1.1%.
  - **No plaintiff or no defendant party:** 0.6–0.8%.
  - **County code not in the FIPS list:** 0.6%.
- **Josh's decisions:** keep the cases with no FJC record, labelled "no FJC record"; give every other gap an explicit label; no imputation.
- **`r/01_build_features.R`:**
  - `circuit`, `diversity_residence`, `county_area_class`: "no FJC record" (or "not recorded" / "county not recorded")
  - `senior_judge_at_filing`: "no judge listed" / "filing date missing"
  - `first_plaintiff_type`, `first_defendant_type`: "no plaintiff listed" / "no defendant listed" / "name not recorded"
  - `plaintiff_firm_cases`, `defendant_firm_rank`: "no plaintiff listed" / "no defendant listed"
  - `case_number_parity`: "not recorded"
- **`r/00_sample.R`:** new labelled covariates built from the FJC fields Josh chose:
  - `arrival_route` (`ORIGIN` in words)
  - `class_action_alleged` (`CLASSACT`: 1 = yes; -8 = no, per the codebook)
  - `in_forma_pauperis` (`IFP`: FP = yes; -8 = no)
  - `pro_se` (`PROSE`: none / plaintiff / defendant / both)

  Each is "no FJC record" when there's no match. The raw columns are unchanged.
- **`r/02_data_checks.R`:** the covariate missing-data check now counts these labels as missing (and reports the share with no FJC record).
- **Leakage section (`EXPLAINER.md`, 7B):** added `defendant_firm_rank` = "no counsel listed" (about a third of cases). A defendant with no lawyer at collection usually never appeared, so the category partly reflects how the case went. The explainer's analysis notes describe the labels.
- **`covariates.xlsx`:** "Built as" now names the labelled versions for `ORIGIN`, `CLASSACT`, `IFP` and `PROSE`.
- **Tested** in R on fake data with no judge, no plaintiff, a `-8` county and a case with no FJC record: each got the right label; the FJC codes came out in words; no blanks were left in any labelled covariate; and the data check counted the labels.
- **Still to look at after the rerun:** missingness in the raw SCALES covariates (`city`, `jury_demand`, `nature_suit`, `jurisdiction`), shown in `scales_missing` in `02_data_checks.R`.

### 34. MDL cases excluded; split by consolidation group; small matching fixes; cap setting fixed
- **From the rerun reports:**
  - MDL cases are 78,626 (16.3%). The largest MDL (2592) has 17,491 cases, and the 10 largest hold 78% of SCALES-flagged MDL cases.
  - Only 511 judge-case matches failed. Most were appeals judges sitting by designation, plus "Executive Committee".
  - The unmatched county codes were almost all US territories, plus Dade County's pre-1997 FIPS code.
- **Josh's decisions:**
  1. **MDL member cases are excluded from the sample** (`r/00_sample.R`, step 2). MDL means SCALES `is_mdl` OR FJC `ORIGIN` 6/13. New views: `non_habeas_cases`, and `mdl_flagged`, which keeps the flags for the checks.
  2. **The holdout is drawn by consolidation group** (`r/03_holdout.R`). A lead case and its members, keyed by court plus lead case number, go entirely to one side; other cases are their own group. 20% of groups are drawn, and the README records the number of groups, the largest group and the actual share of cases in the holdout.
  3. **Small fixes applied:**
     - Appeals-court and international-trade judgeships were added to the judge directory, for visiting judges only (`reference/build_reference.py`, `fjc_district_judges.csv`, now 1,638 rows).
     - "Executive Committee" now counts as unassigned.
     - County codes in Puerto Rico, Guam, the Virgin Islands, American Samoa and the Northern Mariana Islands become **"US territory"**.
     - FIPS 12025 (old Dade County) is mapped to 12086 (Miami-Dade).
- **Bug fixed (found in the rerun):** the report still showed the old cap (30 Dec 2017) because the setting in `00_sample.R` only applied if `duration_cap_start` didn't already exist in the R session, so an old value lingered. The cap dates are now set from the file every time. A deliberate override is `duration_cap_start_override` / `fjc_data_through_override`.
- **`r/02_data_checks.R`:** the related-cases section reports the MDL cases excluded (with the SCALES/FJC agreement, computed before exclusion), that none are left, and the consolidation groups. The split item is no longer open.
- **`r/04_random_case.R`:** new `case_pool <- "mdl"` to view an excluded MDL case.
- **Also updated:** `EXPLAINER.md` (data-set note, the `03` and `04` rows, leakage section D), `reference/README.md` and `covariates.xlsx`.
- **Tested** in R on fake data:
  - 31 MDL cases excluded, including one flagged only by the FJC, leaving 69
  - two consolidation groups each kept on one side of the split, and no MDL cases in the split file
  - "Executive Committee" counted as unassigned, and Denny Chin matched as a visiting judge
  - Puerto Rico and Guam counties counted as "US territory", and 12025 counted as urban
  - an old cap value in the session ignored, and the override working
- **Consequence:** the sample is smaller (about 403,400 cases instead of 482,028). No split had been drawn yet, so nothing needs redrawing.

### 35. MDL transfer-outs and overlong cases excluded from the sample
- **Josh's decisions, before drawing the split:**
  1. **Cases that ended by MDL transfer out** (FJC `DISP` 10; 4,251 in the previous sample) are excluded, alongside the MDL member cases. They were sent to an MDL court, so leaving this court wasn't a real ending.
  2. **Overlong cases are excluded** (748 in the previous sample): cases lasting longer than the 3,103-day cap, or still pending in the FJC file on 30 Jun 2026.
- **The explainer (Josh's wording, verbatim):** "The analysis population excludes the 748 cases still pending (or lasting) beyond 3,103 days; results describe cases resolved within about 8.5 years."
- **Selection on the outcome (told to Josh):** both exclusions use how the case ended. The MDL transfer-out exclusion follows the same reasoning as the MDL exclusion. The overlong exclusion **truncates the dependent variable**: duration estimates will be somewhat shorter than for all 2016–17 cases, and the models say nothing about cases lasting over about 8.5 years. The effect is small (about 0.2%), but it must be stated in the write-up. Both exclusions are applied **before the split**.
- **`r/00_sample.R`, restructured so duration is calculated once:**
  - `mdl_flagged` gains `mdl_transfer_out`, and `analysis_cases_raw` drops those cases.
  - The de-duplicated cases are now `all_cases_dedup`.
  - The best FJC link (`best_link`, `best_link_unique`) and a new per-case **`case_duration`** view are computed on them.
  - **`all_cases`** (the base sample) = `all_cases_dedup` minus `longer_than_cap` cases.
  - `analysis_fjc_base` now joins the population to `best_link_unique` and `case_duration`, rather than recalculating duration, so the exclusion and the dependent variable use the same calculation.
  - `is_overlong` is kept but is always FALSE in the sample. `event_observed` is FALSE only for transfers to another district.
- **`r/02_data_checks.R`:** new lines report both exclusions (with the outcome-selection warning). The duplicate checks now compare against `all_cases_dedup`, so excluded overlong cases aren't counted as duplicates.
- **Also updated:**
  - `EXPLAINER.md`: data-set note (MDL transfer-outs next to the MDL decision; overlong exclusion stated explicitly, with Josh's sentence), dependent-variable note, and leakage section D ("Selecting the sample on the outcome")
  - `covariates.xlsx`: the `is_overlong` description
- **Tested** in R on fake data:
  - a non-MDL case ending by MDL transfer out and an open case still pending in the FJC file (overlong) were both removed, leaving 67 of 69
  - the duplicate check still showed 0
  - the report named both exclusions
  - the split ran on the reduced sample
- **Expected effect on the real sample:** about 403,402 − 4,251 − 748 ≈ 398,400 cases. Confirm with the rerun.

### 36. Holdout split made, locked and backed up
- **Made on FarmShare** by `r/03_holdout.R` on 24 Oct 2026 at 17:56 UTC, for population `"all"`. It is a random 20% of consolidation groups, seed 226.
- **Result:**
  - 398,403 cases: holdout **79,694 (20.0%)**, training 318,709
  - holdout share by year: 2016 20.2%, 2017 19.8%
  - 393,053 groups, 1,598 of them with more than one case; the largest has 1,136 cases
  - 0 duplicate case IDs
- **Locked** with `chmod a-w ~/scales_project/holdout_split_*`. **Backed up** to the Dropbox `misc/` folder (`holdout_split_all.csv`, `_README.txt`, `.md5`). The backup's MD5 matches the recorded fingerprint: `1ea22af93366a54497e2798b91899040`.
- **Note:** the split's README text lists the MDL exclusion but not the later exclusions of MDL transfer-outs and overlong cases (change 35). The template in `03_holdout.R` hadn't been updated. **The split itself was drawn from the full definition** (398,403 cases). The template is now fixed for any future split. The existing README is locked and was left as made.
- **From here on:** analysis uses `train_fjc` / `train_cases`. `judge_group` and `cause_group` now count training cases only. The holdout stays untouched until the final evaluation.

### 37. New script: feature selection (`r/05_feature_selection.R`)
- **Why:** Josh asked for a feature-selection file and whether to use something other than `cor()` for the correlation table. `cor()` measures linear association between numeric variables only. Most covariates are categorical, with arbitrary codes, so the script uses the measure that fits each pair: |Spearman| for two counts (rank-based, so skewed counts don't dominate), bias-corrected Cramér's V (Bergsma 2013) for two categorical variables, and the correlation ratio eta for one of each. All run from 0 to 1.
- **What it does:**
  - **Uses training cases only** (`train_fjc`). Stops if the holdout split doesn't exist.
  - **The covariate list** is the 35 chosen in `covariates.xlsx` that are built (the constant `is_mdl`/`mdl_any` and `is_overlong` are left out). Each has a type and leakage tier from EXPLAINER section 7, and the list is easy to edit.
  - **Outputs:** the number of levels and the smallest level's count; the missing or labelled-missing share; constant variables flagged; every pair's association; pairs at or above 0.7 listed; and each covariate's association with log(1 + duration) for cases that ended in court (`event_observed`). Censored cases are left out there, so it's a screening tool, not a survival model.
  - Writes to `~/scales_project/feature_selection/`. It changes no data and drops no variables; the decisions are Josh's.
- **Tested** on fake data:
  - The formulas were checked against known answers: Cramér's V is 1 for a variable with itself and about 0 for independent ones, and eta equals the square root of R² from `lm`.
  - A planted duration effect was picked up (arrival route, eta 0.99).
  - Constant variables are flagged.
  - Not yet run on the real data.

### 38. Feature selection: pairs use only cases where both variables are recorded
- **Why:** on the real data, the first run (change 37) gave a cluster of pairs at 0.707–0.725 among unrelated FJC variables: in forma pauperis, class action, county type, diversity residence and arrival route. The cause is the missing-value label. Cases with no FJC record carry "no FJC record" in every FJC variable, and Cramér's V reads that perfectly shared level as association. A perfectly shared level forces V to at least 0.707, however rare it is. In a simulation, two unrelated variables scored 0.707 with a 1.5% shared label, and 0 on the cases with both recorded. Josh approved the fix.
- **Change in `r/05_feature_selection.R`:**
  - Each pair is now computed on cases where **both** variables are recorded. Missing labels ("no FJC record", "not recorded", "county not recorded", "no judge listed", "filing date missing", "no plaintiff listed", "no defendant listed", "name not recorded", and blanks) are left out of that pair.
  - Real categories such as "unassigned", "no counsel listed" and "pro se / no counsel" are kept.
  - `fs_association_matrix.csv` gains an `n_both` column, the number of cases used for each pair.
  - The association with duration is unchanged: missing labels stay there as their own category, because duration is never labelled.
- **Tested** on fake data by planting a shared "no FJC record" label in two unrelated variables: the pair now scores 0, on the 48 cases with both recorded.

### 39. Feature selection: rank-based and recorded-only duration measures
- **Why:** in the second real run (after change 38), six FJC-derived variables scored almost the same against duration (0.33–0.39): pro se, county type, diversity residence, arrival route, class action and in forma pauperis. That suggested the shared "no FJC record" category was driving them. Separately, Josh asked why log duration was used. It was Claude's choice, made to tame the long right tail; a rank-based measure avoids choosing a scale at all. Josh asked for both additions.
- **Change in `r/05_feature_selection.R`:** `fs_dv_association.csv` now has four measures per covariate, for cases that ended in court:
  - `rank_all`: eta on the rank of duration. This equals the square root of the Kruskal–Wallis epsilon-squared, H / (n − 1). The table is now sorted by this.
  - `log_all`: eta with log(1 + duration), as before.
  - `rank_recorded`, `log_recorded`: the same measures, on cases where the covariate is recorded (missing labels left out).
  - For the four counts, all columns are |Spearman|, which is rank-based anyway.
  - Also added: `n_ended` and `n_ended_recorded`.
  - A big drop from `_all` to `_recorded` means the missing category is doing the work.
- **Tested** on fake data:
  - Eta on ranks equals sqrt(H / (n − 1)) from `kruskal.test` (0.414 both).
  - With planted short durations for "no FJC record" cases, in forma pauperis scored 0.97 (log) and 0.48 (rank) on all cases, against about 0.15 on recorded cases only.
  - The log measure reacted much more than the rank one to the planted cluster of very short cases.

### 40. New script: `r/02-a_data_checks_fjc.R` (cases with no FJC record)
- **Why:** in change 39's real run, the six FJC-derived covariates lost almost all of their association with duration once the "no FJC record" cases were left out. So whether a case has an FJC record is itself strongly related to duration. The question is whether that's a linking gap (harmless) or reflects how the case ended (leakage), for example cases opened in error, re-filed or sealed. Josh asked for a separate script with this name.
- **What it reports,** for training cases only, with counts only and no docket text or party details:
  1. Cases by FJC status: linked; shared record (an FJC record matched to two cases, so neither gets FJC data); no match.
  2. Duration percentiles and the share ending within 0, 30 or 90 days or lasting over 3 years, by status.
  3. SCALES case status, duration status and end-date source; docket size; and the share of cases whose docket mentions opened in error, duplicate or re-filed, transfer, remand, consolidation, voluntary dismissal or sealing. This compares every no-FJC case with a same-size random sample of linked cases, ordered by hash with seed 226 so the sample is the same each run.
  4. The no-FJC share by year, court and nature of suit, and the courts holding the most no-FJC cases.
  5. For linked cases: how closely the SCALES and FJC termination dates agree, since no-FJC cases rely on SCALES dates alone.
- **Tested** on fake data in which 6 training cases had no FJC match, 2 shared one record, and one docket said "Case opened in error". The counts (44 / 6 / 2) and the wording share (12.5%, 1 of 8) came out right. Not yet run on the real data.

### 41. New guide: `FEATURE_SELECTION_GUIDE.md`
- **Why:** Josh asked for a heavily annotated document explaining the functions in `r/05_feature_selection.R`, with links to explainers on Spearman and Cramér's V.
- **What it covers:**
  - Why `cor()` isn't enough for categorical covariates.
  - Each section of the script, with the code and a line-by-line explanation of `cramers_v()` (chi-square, bias correction), `eta()`, `assoc()`, the pair loop and the rank and log duration measures.
  - How to read each output file, worked examples and cautions (leaky variables, many levels, one-at-a-time associations).
  - A quick reference of the R functions used.
  - Links to Laerd Statistics, Statology, Wikipedia, Bergsma (2013) and the R documentation, all checked to load.
- No code changed.

### 42. Cases with no FJC record EXCLUDED from the sample (after the split; split not redrawn)
- **Decision (Josh, 24 Oct 2026):** "let's just drop the no fjc cases."
- **Why:** `02-a_data_checks_fjc.R` (change 40) on real training data found 5,982 training cases (1.88%) with no FJC match, and none with a shared record. Compared with linked cases:
  - median duration 3 days, against 235
  - 29.6% ended on day 0, against 0.2%; 74% within 30 days, against 8%
  - median 3 docket entries, against 23; 63% had 5 or fewer, against 4.5%
  - "transfer" in the docket 24.3% of the time, against 7.9%; voluntary dismissal 4.5%, against 18.4%; remand 2.6%, against 11.0%; "opened in error" 6.6%, against 4.3%
  - S.D. Florida had 1,622 of them (27%; 11.9% of its cases), and E.D. North Carolina 7.3% of its cases
  - When both dates exist, SCALES and FJC end dates agree on the same day 96.7% of the time, so the short durations are real; the cases just aren't ordinary litigation.

  They look like administrative case numbers: cases moved within days, opened in error and so on. So "no FJC record" partly records the outcome (leakage), and with no FJC `DISP` code, transfers among them couldn't be censored.
- **Change:**
  - `r/00_sample.R`: `all_cases` now also requires an FJC record in `best_link_unique`. This drops both kinds of case: no match, and an FJC record shared with another case.
  - Results describe cases with an FJC record, so all FJC covariates are now recorded for every case in the sample.
- **The split was not redrawn.** It was a random draw of consolidation groups that didn't depend on FJC status, so removing the same rule-defined subset from both sides leaves a random holdout of the smaller population. The rule was chosen from training data only.
- **New check in `r/02_data_checks.R`:** the number excluded, plus a PASS/FLAG line comparing the share dropped from training and holdout. It FLAGs if the shares differ by 0.3 points or more, or if the holdout share leaves 19.5–20.5%. It also gives the holdout share by year, and saves `checks/presplit_no_fjc_split_balance.csv`. Counts only.
- **Other edits:**
  - `r/02-a_data_checks_fjc.R` now reads the split's training cases from *before* the exclusion, so it still documents the excluded cases.
  - `r/03_holdout.R`'s README template lists the exclusion. The existing locked README is unchanged.
  - The EXPLAINER has a new top note and a leakage-section note.
- **Side effects:**
  - `judge_group` and `cause_group` thresholds (20 and 100 training cases) are recounted on the smaller sample, so a few judges or causes may move into or out of "other".
  - `05_feature_selection.R` results will change: the "no FJC record" categories disappear.
- **Tested** on fake data with 8 no-FJC training cases (6 with no match, 2 shared): the population fell from 69 to 61; the balance check FLAGged the deliberately lopsided fake set (8 training, 0 holdout); `02-a`, `04` and `05` ran. Not yet run on the real data.

### 43. New script: `r/02-b_data_checks_judges.R` (judge reassignment)
- **Why:** SCALES's judge field is the judge at collection (2020–21), so `judge_group` and `senior_judge_at_filing` may reflect reassignments that happen more often in long cases (leakage). Josh asked for a check on a random training sample of about 10,000 cases: (1) the initial assignment on the docket compared with the SCALES judge; (2) reassignment wording; and a frequency table of each.
- **What it does:**
  - **Sample:** 10,000 training cases (`n_sample`), in a fixed random order (hash of the case ID), so each run draws the same cases.
  - **Docket entries:** only entries mentioning assign, recus or "transferred to Judge" are read into R.
  - **(1) First assignment:** the first "assigned to" entry, excluding "reassigned to" and preferring a non-magistrate assignment, so a referral like "assigned to Magistrate Judge X for discovery" isn't mistaken for the initial assignment. It's a match if the SCALES judge's surname, cleaned as in `01_build_features.R`, appears in the 150 characters after "assigned to".
  - **Categories:** same judge; DIFFERENT judge; no initial assignment entry found; SCALES judge "unassigned"; blank.
  - **(2) Wording:** reassign / re-assign, "no longer assigned", recus(al), "transferred to (the) Hon./Judge…".
  - **Tables:** (1); (2); (1) × (2); by duration band (training only); by court.
  - **Spot-check file:** 200 cases with the 150-character assignment text, judge names only, to check the matching by hand.
- **Tested** on fake dockets with 44 training cases. All were classified correctly: 10 same judge; 5 with a different first judge plus reassignment wording; 3 where a magistrate referral came first, correctly skipped (same judge); 2 recusals with no assignment entry; 24 with no assignment wording. Not yet run on the real data.

### 44. Judge reassignment check, version 2: tighter rules after the spot-check
- **Why:** on the first real run (10,000 training cases), Josh found both rules noisy:
  - (1) gave "different judge" for 45.5% of comparable cases, and 100% in S.D. Fla. and E.D. Mich.
  - (2) flagged 24.7% of cases.
  - Of the 99 "different judge" cases in the 200-case spot-check, the matched entry was often not an initial assignment:
    - 49 were text like "Judge X **no longer assigned to the case**", which is itself a reassignment entry, read as the first assignment.
    - 16 were phrases like "assigned to serve as panel mediator", "assigned to the standard track", "assigned to a judge who participates in the cameras pilot" or "assigned to this case. Please use the new case number".
    - 34 looked like real assignments.
  - 14 of the 101 "same judge" cases also had reassignment wording, for example magistrate-only changes.
- **Changes in `r/02-b_data_checks_judges.R`:**
  - **(1)** "assigned to" must now be followed by a judge title (Hon., Honorable, Judge, Chief, District, Senior, Magistrate, U.S.), optionally after "the calendar of" or "the docket of", and not preceded by "no longer". Magistrate referrals are still skipped where possible.
  - **(2)** Wording is split into district-judge changes (reassigned to [non-magistrate] judge; "Judge X no longer assigned" not preceded by "magistrate"; recusal; transferred to [non-magistrate] judge) and **magistrate-only changes**, reported separately and not counted. The version-1 broad rule is kept as a column for comparison. "Motion to reassign" no longer counts.
  - **New spot-check file** `judges_reassign_spotcheck_wording.csv`: 200 wording-flagged cases with about 120 characters around the match. The comparable-case spot-check gains a `reassign_snippet` column.
- **Tested:** the new patterns were checked on 14 phrases modelled on real docket text, and each was classified as intended. The fake-docket test gives the same correct classification as in change 43. Not yet run on the real data.

### 45. Decision: court in the main model; judge, senior status and magistrate referral only in a sensitivity model
- **Decision (Josh, 24 Oct 2026):** the main model uses `court`. `judge_group`, `senior_judge_at_filing` and `any_referral` (referral to a magistrate judge, which is how "magistrate" was read) are used only in a sensitivity model: court plus these three.
- **Why:**
  - The SCALES judge field is the judge at collection.
  - Version 2 of `r/02-b_data_checks_judges.R` (change 44), on 10,000 training cases, found:
    - district-judge reassignment wording in 16.4% of cases, rising from 10.4% of cases ending within 90 days to 36.3% of cases over 3 years
    - a different SCALES judge from the first docketed assignment in 25.2% of the cases where that entry exists (3,358)
  - Both rules are still too noisy to correct the variable case by case (Josh's review of the spot-check files).
  - `senior_judge_at_filing` comes from the same field. `any_referral` happens after filing and is associated with `judge_group` (Cramér's V 0.84).
- **Why not drop reassigned cases instead,** as Dobbie & Song (2015) do for undocumented original judges:
  - Their exclusions followed judge retirements, unrelated to individual cases.
  - Here, reassignment rises with duration, so dropping those cases would select the sample on the outcome.
- **Recorded in:** `EXPLAINER.md` section 7B, a new subsection "Decision: court in the main model…". It includes the costs of the choice, wording for the write-up, and references:
  - Dobbie & Song 2015; Ganglmair, Helmers & Love 2024; Schwartz et al. 2024 (SCALES)
  - Kaufman et al. 2012; Montgomery, Nyhan & Torres 2018; Fong & Tyler 2021

  The references were found and checked by a research subagent. The first three were read for the relevant passages; the links were checked.
- No code changed. The three variables are still built and stay in `05_feature_selection.R`'s covariate list.

### 46. Project put on GitHub (private)
- **Josh's request:** push the files to GitHub, as a private repository named "MS&E 226--lawsuit duration project". GitHub doesn't allow "&" or spaces in names, so it's `josharosenthal/MS-E-226--lawsuit-duration-project`, with the full title as its description.
- **Contents:** code and docs only, as Josh chose:
  - shell, Python and R scripts
  - `EXPLAINER.md`, `CHANGES.md`, `FEATURE_SELECTION_GUIDE.md`, `BRIEF_for_Claude_Code.md`, `RUN_SUMMARY.md`
  - `covariates.xlsx`
  - `reference/` tables and `fjc_district_crosswalk.csv`
- **Left out** via `.gitignore`:
  - `misc/`: FarmShare outputs, including the holdout split and reports with judge and firm names and docket snippets
  - any `.parquet` file
  - the early output `closed_civil_by_cause_titlesection_usc.csv`
  - rendered `.html` copies of the docs
  - the empty `unzip` file, and Mac and R clutter
- The staged files were scanned for passwords and keys before the push; none were found.
- **Note:** the git repository lives inside the Dropbox folder. Avoid editing the same files on two machines at once.

### 47. New `DATA_DICTIONARY.md`
- **Josh's request:** a data dictionary of the feature candidates, including a sense of the values of the covariates with few categories.
- **Contents:**
  - **All 35 covariates in `05_feature_selection.R`:** meaning, source (SCALES / FJC / derived), type, levels, smallest level and % missing, leakage tier, and main or sensitivity model (change 45). Levels, smallest level and % missing come from the 25 Oct 2026 FarmShare run: 312,727 training cases, after the no-FJC exclusion.
  - **The values** of every covariate with 15 or fewer categories (plus `diversity_residence`). The code meanings come from the R code. The rough mix of values comes from the best counts on the Mac: `features_report_coverage.csv` (all 549,960 civil cases, before exclusions) and the pre-split data-check tables. Each source is labelled.
  - **Rare categories** (fewer than about 50 training cases) with possible merges. These are suggestions only, not decisions.
- **Not yet available:** exact training counts per category, especially jurisdiction, jury demand and pro se. That needs a small addition to `05_feature_selection.R` and one FarmShare run.
- **The FJC `RESIDENC` code meanings** are given from the FJC codebook, flagged to check before relying on them.
- No code changed.

### 48. `05_feature_selection.R` also writes `fs_levels.csv` (training counts per category)
- **Why:** to put exact training counts in `DATA_DICTIONARY.md` (change 47), which had only rough shares from wider case sets, and none for jurisdiction, jury demand or pro se. Josh approved.
- **What it writes:** one row per category: variable, value, training cases, % of training cases with a duration value. For covariates with up to 15 categories it lists every category; for larger ones, the 5 most common and the 10 rarest. Counts only.
- **Tested** on fake data (every covariate has 15 or fewer categories there, so all were listed) and on simulated data with a 30-category variable (5 most common plus 10 rarest shown). Nothing else in the script changed.

### 49. `DATA_DICTIONARY.md` filled in with exact training counts
- **Source:** `fs_levels.csv` from the 25 Oct 2026 FarmShare run, 312,727 training cases. It replaces the rough shares from wider case sets used in change 47, and adds jurisdiction, jury demand and pro se.
- **New section "Things the counts turned up":**
  - weekend filings (1.6%)
  - duplicate or odd city labels ("NMI" and "Northern Mariana Islands", "7 North Platte")
  - 48 training cases with a habeas-type nature of suit (510, 535) but a non-habeas cause, which remain because the habeas exclusion works on the cause. This is flagged for Josh's decision; the sample is not changed.
  - single-case categories
  - "no counsel listed" at 30% for `defendant_firm_rank`
- **The rare-categories table** now uses training counts; the merge options are still suggestions only.
- No code changed.

### 50. Residual habeas cases excluded by nature of suit (after the split; split not redrawn)
- **Josh's request:** "take out the residual habeas cases for cleanliness". The data dictionary (change 49) found 36 training cases with nature of suit 510 (Motions to Vacate Sentence) and 12 with 535 (Death Penalty) still in the sample, because the habeas rule worked on the cause (28 U.S.C. 2241/2254/2255) only.
- **Change in `r/00_sample.R`:** `non_habeas_cases` also drops any case whose nature-of-suit code is in `habeas_nos_codes`. That's `463` Habeas Corpus – Alien Detainee, `510` Motions to Vacate Sentence, `530` Habeas Corpus – General and `535` Death Penalty, whatever its cause.
  - **Codes 463 and 530 were added by Claude** as the other habeas natures of suit. Their training counts aren't known yet: each has at least 38, since neither was among the 10 rarest. The list is one line, so Josh can trim it.
  - Cases with no nature of suit are kept.
- **The split is not redrawn,** as in change 42: the same rule applies to training and holdout.
- **New PASS/FLAG line in `r/02_data_checks.R`:** cases dropped from each side and by code, saved as `checks/presplit_habeas_nos_split_balance.csv`. It FLAGs if the two sides' shares differ by 0.1 points or more.
- **Fix to the no-FJC balance line (change 42):** it now counts only cases still in the de-duplicated sample. Otherwise cases removed by another rule, such as these habeas cases, would also count as "no FJC record", since excluded cases get no FJC link.
- **Docs:** the EXPLAINER has a top note on the exclusion, and `DATA_DICTIONARY.md` section 3 is updated. The dictionary's counts are from before this exclusion.
- **Tested** on fake data, with two training cases and one holdout case given habeas natures of suit (530, 510 with a leading space, 535) and one given a blank nature of suit:
  - the population went from 61 to 58; the blank case was kept
  - the balance line reported 2 training and 1 holdout, by code
  - the no-FJC line stayed at 8
  - with no habeas cases, the line is PASS with "none"
  - `05` and `02-c` ran
  - Not yet run on the real data.

### 51. New script: `r/02-d_data_checks_prose.R` (SCALES vs FJC: who has no lawyer)
- **Named 02-d** (first written as 02-c, then renamed before upload so Josh's oddities script could be 02-c).
- **Josh's request:** confirm the cross-accuracy of a missing firm (plaintiff or defendant) and that party being marked pro se.
- **What it does:** on training cases, it compares SCALES `plaintiff_firm_cases` = "pro se / no counsel" with FJC `PROSE` = plaintiff or both, and SCALES `defendant_firm_rank` = "no counsel listed" with FJC `PROSE` = defendant or both. For each side it reports:
  - the cross-tab (plaintiffs with a lawyer split into "with firm" and "no firm listed")
  - the share of SCALES "no lawyer" that the FJC calls pro se, and the reverse
  - overall agreement and Cohen's kappa
  - the 10 largest natures of suit and courts in each kind of disagreement

  "No plaintiff/defendant listed" is left out as not comparable. Counts only.
- **Expected result:** good agreement for plaintiffs. Weaker for defendants, because defendants who never appear have no counsel in SCALES but aren't recorded as pro se by the FJC; that's the leakage noted in EXPLAINER 7B.
- **Tested** on fake data with planted values:
  - plaintiffs: 10 flagged by both, 2 by SCALES only, 1 by the FJC only, giving 93.2% agreement and kappa 0.824
  - defendants: 20 with no counsel, 3 of them pro se in the FJC, giving kappa 0.161
  - one crash, when a disagreement group had a single value, was fixed
  - Not yet run on the real data.

### 52. New script: `r/02-c_data_checks_oddities.R` (case headers for odd values)
- **Josh's request:** as 02-c, a script to pull up the header information for cases with:
  - a blank nature of suit
  - a blank jurisdiction, or "Local Question"
  - a single-case cause title
  - an unmatched county code
  - a defendant whose name isn't recorded
- **What it does:**
  - Flags these cases among training cases; a case can have several flags.
  - For each one, shows the SCALES header (court, case number, case name if present, office, filing date, status, judge, nature of suit, cause, jurisdiction, jury demand, party counts) next to the FJC record's NOS, JURIS, COUNTY, TITL/SECTION and ORIGIN, where the FJC file has them.
  - For "name not recorded", also shows the first defendant's party row (name, role, party type).
- **Privacy:** the console shows counts and a compact table without names. The full headers, with case names, are saved to `checks/oddities_cases.csv` only.
- **Tested** on fake data with one planted case per flag: all six were found, plus one blank nature of suit already in the test data. Optional columns are skipped when missing. Not yet run on the real data.

### 53. Decision: "large-firm list, headcount not given" left as is
- **The question:** this `defendant_firm_rank` category (277 training cases) covers the 5 firms BCG lists without a headcount: Steptoe LLP, Kelley Drye & Warren, Porter Wright Morris & Arthur, Milberg Coleman Bryson Phillips Grossman, and GrayRobinson.
- **Web search of their size** (25 Oct 2026):
  - **Steptoe:** more than 500 lawyers and staff, and 300+ lawyers in D.C. (firm site), so about ranks 101–140.
  - **Kelley Drye:** 248 attorneys (ILRG, undated) or about 350 (U.S. News), so ranks 121–160.
  - **Porter Wright:** 177 attorneys (ILRG 2025), so ranks 161–180.
  - **GrayRobinson:** 244 attorneys (ILRG), so ranks 141–160.
  - **Milberg:** 60+ attorneys (firm site, Oct 2024), smaller than any ranked firm. It's also a plaintiffs' class-action firm, so its matches as a defendant's lead counsel are worth checking if this variable matters.
- **Decision (Josh):** leave the category as is. The outside sources count differently from BCG/Am Law, and only 277 cases are affected, so it isn't worth editing the reference file and rebuilding the features.
- **Recorded** in `DATA_DICTIONARY.md` section 3. No code or reference data changed.

### 54. Nature of suit 550 (Prisoner: Civil Rights) excluded, for consistency with 1983pr (after the split; split not redrawn)
- **Decision (Josh, 25 Oct 2026):** "let's drop 550 (prisoner civil rights) for consistency."
- **Why:** prisoner civil-rights cases were meant to be excluded through the cause rule (42:1983pr). But nature of suit 550 was still the most common nature of suit in training: 27,727 cases, 8.9% (`fs_levels.csv`, change 49). These cases list other causes, such as plain 42:1983.
- **Change in `r/00_sample.R`:** `550` is added to `habeas_nos_codes`, the nature-of-suit exclusion from change 50. 555 Prison Condition and 560 Civil Detainee are not excluded (not requested).
- **The split is not redrawn,** as in changes 42 and 50.
- **`r/02_data_checks.R`:** the balance line is relabelled "Habeas / prisoner nature-of-suit exclusion". It now uses a **two-proportion z-test** (FLAG if |z| > 3) instead of a fixed 0.1-point tolerance. At about 9% of cases, a fixed tolerance would FLAG on chance differences; on the real data a 0.2-point chance gap gives z ≈ 1.8.
- **Expected effects:**
  - About 27,700 fewer training cases, and about 6,900 fewer holdout cases
  - The pro se plaintiff and in forma pauperis shares fall
  - The `judge_group` and `cause_group` thresholds are recounted
  - `05_feature_selection.R` results change
  - `DATA_DICTIONARY.md` counts are from before this exclusion; they need a refresh after the next run
- **Docs:** the EXPLAINER's data-set note and top exclusion note are updated, and the dictionary has a note.
- **Tested** on fake data with one planted 550 case added to the change-50 test: the population fell from 58 to 57, the balance line lists "550 1" with z = −0.02 (PASS), and with no such cases it shows "none" and PASS. Not yet run on the real data.

### 55. Nature-of-suit exclusions put ON HOLD; balance test first; 540, 555, 560 added as candidates
- **Josh's request:** check the balance as a statistical test before deciding to exclude. If excluding, also take out 555, 560 and 540, so include all of those among the potential exclusions.
- **This supersedes the exclusions in changes 50 (habeas natures of suit) and 54 (550).** Nothing is excluded by nature of suit for now. Claude treated the four habeas codes from change 50 as candidates too, so the whole set is decided together.
- **Change in `r/00_sample.R`:**
  - `candidate_nos_codes` = 463, 510, 530, 535 (habeas) and 540, 550, 555, 560 (prisoner).
  - `exclude_nos_codes` = none. Putting codes there applies them, by the same both-sides rule as change 42; the split is not redrawn.
  - The old `habeas_nos_codes` is gone.
- **`r/02_data_checks.R`:**
  - **(a) "APPLIED" line:** what `exclude_nos_codes` removed from each side, with a two-proportion z-test (PASS if |z| ≤ 3).
  - **(b) New "CANDIDATE" check:** for each candidate code not yet applied, plus the habeas group, the prisoner group and all candidates together, the training and holdout cases that excluding it would remove from the current sample, the share of each side, the z-score and whether it's balanced. Printed and saved as `checks/presplit_nos_candidate_balance.csv`. Counts only.
- **What the test can and can't say:** a balanced result means the holdout would stay representative after the exclusion. It doesn't say whether excluding is right; that's a decision about the population.
- **Docs:** the EXPLAINER's data-set note is restored, its top note now describes the candidates as under consideration, and the dictionary note is updated.
- **Tested** on fake data with planted 510, 530, 550 (training) and 535 (holdout):
  - With nothing applied, the population stays at 61, and the candidate table counts each code by side (all codes together: 3 training, 1 holdout, z = 0.13).
  - With 530 and 550 applied, the population is 59, the APPLIED line reports 2 training and 0 holdout, and the other six candidates are still tested.
  - Not yet run on the real data.

### 56. Oddity cells highlighted
- **`misc/oddities_cases.xlsx`** (Josh's resave of `oddities_cases.csv`): for each flagged case, the cell(s) that made it odd are highlighted in yellow, with a comment naming the flag, and the flag column is shaded orange. The cells by flag:
  - `nature_suit` for blank nature of suit
  - `jurisdiction` for blank or "Local Question"
  - `cause_title` for single-case titles
  - `county_area_class` and `fjc_COUNTY` for unmatched county
  - `first_defendant_type` and `first_defendant_name` for name not recorded

  71 flags across 70 cases: 1 blank nature of suit, 1 blank jurisdiction, 12 Local Question, 6 single-case titles, 39 unmatched county, 12 name not recorded. A backup of the unhighlighted file was kept in the session scratchpad. `misc/` is not on GitHub.
- **02-d result** (real data, training): plaintiffs 98.6% agreement, kappa 0.962; defendants 70.9% agreement, kappa 0.084. Only 7,279 of 94,701 SCALES "no counsel listed" defendants are FJC pro se.
- No code changed.

### 56. Recodes for odd values (rules in a new section 7a of `r/00_sample.R`)
- **Decisions (Josh, 25 Oct 2026)** were made in a forked session reviewing `misc/oddities_cases.xlsx` (from `02-c_data_checks_oddities.R`, training cases). The fork relayed them here, since this session owns `CHANGES.md`.
- **The rules:** every fix is a general rule, not a list of cases, so training and holdout are treated alike. They're applied in a new view `analysis_fjc_recoded`, which `analysis_fjc` now reads, so `case_features.parquet` is not rebuilt.
  1. **Jurisdiction "Local Question":** left as is. All 12 are in Guam (7) and the Virgin Islands (5), and the FJC agrees (JURIS 5).
  2. **`county_area_class`:** "unmatched county code" with FJC `COUNTY` 75010 (the FJC's code for the Northern Mariana Islands; 38 training cases, all nmid) becomes "US territory". South Boston (51780, W.D. Va., 1 case) stays "unmatched county code", per Josh.
  3. **`first_defendant_type` = "name not recorded"** (12 training cases), by the first defendant's name in `parties.parquet`. The first defendant is defined as in `01_build_features.R`.
     - starts with "$" becomes **"property (in rem)"**, a new category (forfeitures such as "United States v. $X in currency", and the txsd "v. $200,000,000.00")
     - "7-11" / "7-Eleven" becomes "business"
     - digits and hyphens only (e.g. "8877380", "6-27750") becomes **"individual"**. These are SCALES-anonymized people, including S.D. Fla. "Schedule A" trademark defendants (anonymous online sellers); Josh chose to treat them as individuals.
  4. **Cause typos:** 3:4301 becomes 38:4301 (USERRA), and 1:102 becomes 42:12102 (ADA). Applied to `cause_title` and `cause_section` before `cause_group` is built.
- **Not yet decided:**
  - **(5)** the other single-case cause titles: 73:201 (Pennsylvania consumer statute) to 28:1332?; 99:9999 (placeholder) to "(no cause)"?; 44:2107 and 36:327 left, to be merged with rare titles
  - **(6)** filling the D. Mass. case's blank nature of suit and jurisdiction from the FJC (NOS 890, JURIS 1)
- **Tested** on fake data with planted cases and decoys:
  - "$12,345.00 in U.S. Currency" became "property (in rem)"; "7-11" became "business"; "8877380" (training) and "6-27750" (holdout) became "individual"; "???" stayed "name not recorded"
  - county 75010 became "US territory"; 51780 was unchanged
  - 3:4301 became 38:4301 and 1:102 became 42:12102, with matching cause groups
  - no rows were added (61 before and after)
  - the oddities check then flagged only the decoys; `02`, `02-c` and `05` ran, and a project without the features file also ran
  - Not yet run on the real data.
- **Docs:** `DATA_DICTIONARY.md` has a "Recodes applied" note and updated rows in the rare-categories table.

### 57. Nature-of-suit exclusion applied (all 8 codes); remaining cause fixes; blank NOS and jurisdiction filled from the FJC
- **Decisions (Josh, 25 Oct 2026):** "1. fix the other odd cases; 2. copy from DMass; 3. move forward with the exclusions."
- **(3) Exclusion, in `r/00_sample.R`:** `exclude_nos_codes <- candidate_nos_codes`, so all eight codes are dropped: 463, 510, 530, 535 (habeas) and 540, 550, 555, 560 (prisoner petitions).
  - **Balance test first** (FarmShare run of 25 Oct, `presplit_nos_candidate_balance.csv`): all eight together remove 44,720 training (14.30%) and 11,259 holdout (14.39%) cases, z = −0.65. Every code and group was balanced (largest |z| = 2.38, for 560).
  - The split is not redrawn. `02_data_checks.R` now reports the exclusion as APPLIED, with its z-test.
- **(1) Cause fixes,** in the recodes section 7a (adding to change 56):
  - 73:201 ("Pennsylvania Consumer Fraud Act", a state statute, 73 P.S. § 201-1) becomes 28:1332 (diversity)
  - 99:9999 ("Report cause code (DO NOT DELETE)", a placeholder) becomes no cause, so `cause_group` "(no cause)"
  - 44:2107 (Presidential Records) and 36:327 (36 C.F.R. Part 327, miscited) are left as they are; they're real but rare, and will go into the rare-title merge
- **(2) FJC fill, as a general rule:** where SCALES `nature_suit` is blank and the FJC record has an NOS code, the code is used, written in SCALES's own wording (its most common label for that code). Where SCALES `jurisdiction` is blank, FJC JURIS is used: 1 = U.S. Government Plaintiff, 2 = U.S. Government Defendant, 3 = Federal Question, 4 = Diversity, 5 = Local Question. This covers the D. Mass. case (FJC NOS 890, JURIS 1).
  - **Caveat:** the fill happens in the analysis view, *after* the nature-of-suit exclusion. So a case with a blank SCALES nature of suit and a prisoner FJC code would not be excluded. That's at most a handful of cases; the 02-c oddities check found only one blank nature of suit in training, and its FJC code is 890.
- **Docs:** the EXPLAINER's top note now records the exclusion as applied, with its size and balance, and says results describe civil cases other than habeas and prisoner petitions. The `DATA_DICTIONARY.md` notes are updated; its counts are from before the exclusion.
- **Tested** on fake data:
  - 73:201 became 28:1332, and 99:9999 became "(no cause)"
  - a case with blank nature of suit and jurisdiction, and FJC NOS 890 / JURIS 3, became "890 Other" / "Federal Question"
  - a planted 555 case was excluded (61 to 60 cases); the APPLIED line reported 1 training and 0 holdout (PASS), and no pending candidates remain
  - 02, 02-a, 02-b, 02-c, 02-d, 04 and 05 all ran
  - Not yet run on the real data.

### 58. Decision: plaintiff representation is one variable, `plaintiff_firm_cases`
- **Evidence:** `02-d_data_checks_prose.R` on training cases after the prisoner exclusion (268,007 cases).
  - **Plaintiffs:** SCALES "pro se / no counsel" (29,772) against FJC `PROSE` plaintiff or both (31,022) agree 98.7%, kappa 0.934. Before the exclusion the figures were 98.6% and 0.962.
  - **Defendants:** SCALES "no counsel listed" (61,558) against FJC defendant pro se (9,342): only 11% of no-counsel defendants are pro se in the FJC, kappa 0.138 (before: 7.7%, 0.084). The remaining mismatches are default-prone case types: 440 civil rights, consumer credit, 446 ADA, copyright, trademark and patent, ERISA, foreclosure.
- **Decision (Josh, 25 Oct 2026):** `plaintiff_firm_cases` is the single plaintiff representation variable in the main model. Its "pro se / no counsel" category is the plaintiff pro se measure, and no separate plaintiff pro se flag is added, to avoid duplicating it. Claude also set out two alternatives, which were not chosen:
  - the same variable with pro se defined by the FJC
  - two variables, a pro se flag plus firm experience among represented plaintiffs, which are collinear in regressions
- **Defendant side:** still open. Josh asked for an explainer on sensitivity models before deciding whether `defendant_firm_rank`, and the defendant part of `pro_se`, move to the sensitivity model.
- **Recorded in:** `EXPLAINER.md` section 7B (new subsection) and the `DATA_DICTIONARY.md` model column for `pro_se` and `plaintiff_firm_cases`. No code changed.

### 59. `DATA_DICTIONARY.md` refreshed with post-exclusion counts
- **Source:** the 25 Oct 2026 FarmShare run (`fs_covariates.csv`, `fs_levels.csv`, `fs_high_pairs.csv`), 268,007 training cases. That's after the no-FJC exclusion, the habeas and prisoner nature-of-suit exclusion, and the recodes (changes 42, 56, 57).
- **Updated:**
  - every level count, smallest level and % missing in section 1
  - every category count in section 2
  - the "pairs that say nearly the same thing", with values
  - section 3: what the exclusion changed most (pro se plaintiffs 22.6% to 11.2%, fee waivers 18.8% to 13.1%, "no counsel listed" 30.3% to 23.0%)
  - section 4: the rare categories, now that the recodes have removed the one-case jurisdiction, nature of suit and cause oddities
  - `defendant_firm_rank`'s model column, now "undecided"
- No code changed.

### 60. Changes 47–59 pushed to GitHub
- Josh asked to push the files to GitHub (25 Oct 2026). Committed and pushed to `josharosenthal/MS-E-226--lawsuit-duration-project`.
- **New files:** `DATA_DICTIONARY.md`, `r/02-c_data_checks_oddities.R`, `r/02-d_data_checks_prose.R`.
- **`.gitignore`:** also excludes the rendered `DATA_DICTIONARY.html` and the private `NOTES_TO_SELF.md`. `misc/` stays excluded.

### 61. New script: `r/06_plots_and_correlations.R`
- **Josh's request:** a new set of files, starting with plots and correlations.
- **What it does:** on training cases, it writes PNGs to `~/scales_project/plots/`:
  - **first, a general histogram of all case durations** (added at Josh's request; he wrote "n-gram", read as histogram): every training case with a duration, in 30-day bins to the cap, with ended and transferred-out (censored) cases stacked in two colours, yearly gridlines, and the quartiles and cap printed underneath (`00_duration_histogram_all.png`)
  - duration histograms, in days and log(1 + days), for cases that ended in court
  - Kaplan–Meier curves (survival package), overall and by jurisdiction, arrival route, `plaintiff_firm_cases` and class action, with transferred-out cases censored
  - box plots of log duration for the 15 largest categories of each main-model categorical, and of the sensitivity categoricals, marked leaky
  - median log duration by each count covariate (50 or more pooled)
  - a heatmap of the covariate association matrix, with values of 0.7 or more labelled
  - a bar chart of each covariate's rank-based association with duration, all cases against recorded-only
- The last two read `05_feature_selection.R`'s saved tables rather than recomputing them.
- Uses base R graphics, so no new packages are needed.
- **Tested** on fake data, including a version with varied planted durations: all 34 plots were produced and checked by eye. Two fixes were made: dropping the explicit Cairo PNG type, which failed on the Mac, and skipping the duration chart when all its values are blank. Not yet run on the real data.

### 62. New script: `r/07-a_random_forest.R`
- **Josh's request:** code to run a random forest on the data.
- **What it does:**
  - Fits `ranger` random forests on training cases for two covariate sets: **main** (the dictionary's main covariates, using court rather than circuit or city, `cause_group` rather than `cause_title`, and `consolidation_role` rather than `is_consolidated`) and **sensitivity** (main plus `judge_group`, `senior_judge_at_filing`, `any_referral`, `defendant_firm_rank` and `pro_se`). `defendant_firm_rank` sits in the sensitivity set for now, pending Josh's decision.
  - **Two kinds** (`rf_outcome`): a regression on log(1 + days) for cases that ended in court, or a random survival forest (log-rank splitting) with transferred-out cases censored.
  - **Judged by out-of-bag error only:** OOB R², RMSE on the log scale and median absolute error in days, or the OOB C-index. The holdout isn't touched.
  - Permutation importance, with each variable's number of categories, because many-category variables can look more important than they are.
  - Unordered factors use `respect.unordered.factors = "order"`, which handles 94 courts and 201 cause groups efficiently.
  - Settings: 500 trees, minimum leaf size 5, seed 226, optional random subsample (`rf_sample_n`), threads from Slurm, and fitted forests saved only if `save_models = TRUE`.
  - **Outputs** in `~/scales_project/models/`: a summary CSV, importance CSVs and an importance plot (leaky variables in red).
- **Needs the `ranger` package.** It isn't part of base R: on FarmShare run `install.packages("ranger")` once. For local testing, Claude installed ranger 0.18.0 from CRAN into the test library only, with Josh's permission.
- **Tested** on fake data with planted durations (removed cases last about 400 days, others about 100), 100 trees:
  - both outcomes ran
  - arrival route was by far the top variable in both forests
  - OOB R² 0.63 (main); OOB C-index 0.65–0.68
  - all output files were written
  - the main-vs-sensitivity message was reworded, since a tiny sample can give a negative gap
  - Not yet run on the real data.

### 63. New script: `r/02-e_data_checks_nocause.R` (cases with no cause of action)
- **Josh's request:** the training data has 3,676 "(no cause)" cases. He asked for summary statistics on whether each has a jurisdiction and a nature of suit, and on court and pro se; then he asked what other data points would be useful.
- **What it does:** on training cases, it compares no-cause cases (`cause_group` "(no cause)": a blank SCALES cause, or the recoded 99:9999 placeholder) with cases that have a cause.
  - **Summary table:** % with a jurisdiction; % with a nature of suit; % pro se plaintiff by the FJC and by SCALES; % where the FJC has a cause title (TITL); median duration of cases that ended; % ending within 30 days; % transferred out; median docket entries; % SCALES stubs; % with no docket; % fee waiver; % class action.
  - **Distributions** for no-cause cases, with each category's no-cause share: jurisdiction, nature of suit, court, FJC pro se, plaintiff representation, arrival route, filing year, first plaintiff type and first defendant type.
  - **The FJC cause title** for no-cause cases.
- **The extra data points were Claude's suggestion** (duration, docket size, arrival route, year, party types, fee waivers, class actions, stub flags), to tell "ordinary case with a missing field" from "odd record", as the no-FJC check did. The stub flags are used only if those columns exist.
- Counts only; it looks at duration, which is allowed on training data.
- **Tested** on fake data with 6 planted no-cause cases (one with a blank jurisdiction, three pro se) plus the recoded 99:9999 case. It found 7, and the summary and distributions match the planted values. Not yet run on the real data.

### 64. First real random-forest run; a "main without n_counsel" set added
- **First FarmShare run of `07-a_random_forest.R`** (log duration, 260,403 training cases that ended in court, 500 trees, about 2.5 minutes per forest):
  - **main:** OOB R² 0.472, RMSE 0.856 (log scale), median absolute error 94 days
  - **sensitivity:** OOB R² 0.523, RMSE 0.814, median absolute error 89 days, so the leaky variables add at most +0.051
  - **Main-forest importance:** `n_counsel` 0.83, far ahead of `nature_suit` 0.35, `cause_group` 0.33, `court` 0.28 and `n_parties` 0.17. In the sensitivity forest, `judge_group` (0.30) and `defendant_firm_rank` (0.28) come next after `n_counsel`.
- **Concern:** `n_counsel` is in the main set but its leakage tier is "leaky": lawyers are added as a case goes on. The `06` plot shows median duration rising from about 48 days with 0 counsel to about 550 days with 20 or more.
- **Change (Josh's request):** `07-a` now also fits **`main_no_counsel`** (main minus `n_counsel`) by default (`model_sets`). It prints "main minus main_no_counsel" and the top 10 variables of both main forests.
- **Also noted:** the Kaplan–Meier plots (`06`, plots 02–03) weren't produced on FarmShare, apparently because the `survival` package isn't available there. Josh doesn't plan to run the survival forest.
- **Tested** on fake data: all three sets ran and the output files were written. The fake data has no `n_counsel`, so the two main sets are identical there. Not yet run on the real data.

### 65. No-cause cases: cause filled from the FJC section (rule a)
- **Why:** `02-e` and two follow-up tables (`nocause_fjc_by_nos.csv`, `nocause_top_causes_by_nos.csv`) showed that for many of the 3,773 no-cause training cases, the FJC record has a statute **section** even when its title is blank or 0. Of the 2,836 cases in the top 60 rows, 1,678 had a numeric section (e.g. 0227 = 47 U.S.C. 227, the TCPA; 2601 = FMLA; 1210 = ADA 12101, cut off by the FJC's 4-character field). The rest were -8 (missing, 529), letter codes (541; Josh noted MI/SC is the FJC's "miscellaneous") and placeholders 99/999 (88).
- **Change (Josh, 28 Oct 2026), `00_sample.R` section 7a:** a case with no SCALES cause (including the 99:9999 placeholder) whose FJC SECTION is a number other than 0, 99, 999 or 9999 gets the SCALES cause that is **most common among training cases with the same nature-of-suit code** whose section matches: exactly, with letters after it, or (for a 4-digit FJC section, which may be cut off) starting with it. If the FJC title is a real number, the title must match too. No match: stays "(no cause)". New column `cause_from_fjc` marks filled cases. The lookup uses training cases only; the same rule applies to holdout cases.
- **Not done:** option (b), filling the rest with the most common cause for their nature of suit. It would invent a cause, and nature of suit is already in the models. MI/SC and other letter codes stay "(no cause)".
- `02-e` now prints how many causes were filled, by cause group (`nocause_0_filled_from_fjc.csv`).
- **Tested** on fake data with 11 planted cases: numeric section, cut-off section (1210 to 12101), title 0, the 99:9999 placeholder and a holdout case were all filled correctly. MI/SC, -8, 99/99, a title mismatch, a section with no match and a nature of suit with no known causes all stayed "(no cause)". The lookup ignored holdout cases (a cause made more common by holdout cases did not win). Fake data without FJC TITL/SECTION columns still runs.
- **Real run (28 Oct 2026, `02-e`):** about 1,990 of 3,773 no-cause training cases filled: 47:227 962, 42:12131 580 (almost all M.D. Fla., from the cut-off FJC "1213"), 28:1332 68, 29:2601 63, 42:12101 48, then small groups. 1,784 stay "(no cause)" (0.7% of training). They differ from cases with a cause: FJC pro se plaintiff 37% vs 12%, IFP 26% vs 13%, ended within 30 days 23% vs 7%, median 152 vs 245 days. Kept as their own group (Josh: no merge with rare causes).

### 66. New script: `r/07-b_short_case_forest.R` (classification forests: is the case short?)
- **History:** first written as a quantile-forest script (`07-b_quantile_forest.R`), never run on the real data. Josh judged it a red herring, because ranger builds the same mean-based trees. A version fitting log duration on short cases only was a misunderstanding and was replaced the same day (28 Oct 2026). The file was renamed.
- **What it does:** two yes/no outcomes, one ranger probability forest each: **ended within 60 days?** and **ended within 120 days?** (`short_cutoffs`). Each is fitted for main, main_no_counsel and sensitivity. The splits target the quick end directly.
- **Which cases:** all training cases with a duration. Cases that ended in court count as short if the duration is at or below the cutoff. A case transferred out after the cutoff is known not to be short, so it's kept as "no". A case transferred out before the cutoff has an unknown outcome and is dropped for that cutoff. Remands count as endings, as elsewhere.
- **Judging (out-of-bag):** AUC, Brier score, and Brier skill (1 − Brier / Brier of predicting the overall share). Also permutation importance (rise in OOB Brier score). It prints "main minus main_no_counsel" and "sensitivity minus main" in AUC for each cutoff. `min.node.size` is 10.
- **Output:** `~/scales_project/models/short_summary.csv`, `short_<cutoff>d_<set>_importance.csv`, `short_<cutoff>d_importance.png`.
- **Tested** on fake data (100 trees): both cutoffs and all three sets ran, and all outputs were written. The planted effect (arrival route) was found (AUC 0.73 at 60 days, 0.83 at 120). Cases transferred out before the cutoff were dropped (7 at 120 days).
- **Fix after the first real run (28 Oct 2026):** every `oob_auc` came out NA. On about 265,000 cases, n_short × n_other is too big for R's whole-number type, so R returned NA. Those counts are now stored as ordinary decimal numbers. Checked on 265,000 fake cases, the AUC is now computed. The Brier scores and importances from the first run were unaffected. First run: Brier skill for main / main_no_counsel / sensitivity was 0.313 / 0.251 / 0.348 at 60 days and 0.332 / 0.257 / 0.361 at 120 days. Rerun after the fix: OOB AUC 0.872 / 0.827 / 0.887 at 60 days and 0.851 / 0.811 / 0.865 at 120 days.
- **AUC by duration band (Josh, 28 Oct 2026):** asks how much of the 120-day result comes from the same cases as the 60-day one. The 120-day short cases split into 0–60 and 61–120 days. The overall AUC is exactly the weighted average of "0–60 vs over 120" and "61–120 vs over 120", weighted by each band's share of the short cases. Also reported: "0–60 vs 61–120" (can the forest tell very quick cases from merely quick ones?). New output: `models/short_120d_by_band.csv` (comparison, pair counts, weight, OOB AUC, per set). The log prints each band's share of the main minus main_no_counsel gap. Counts only, no case identifiers; the other outputs are unchanged. **Tested** on fake data: the weighted band AUCs added up to the overall AUC (0.7234 main, 0.8223 sensitivity), and a band file was written for 120 only.

### 67. New script: `r/02-f_data_checks_endings.R` (balance of cases that left the court)
- **Why (Josh, 28 Oct 2026):** if transferred-out cases can't be matched to their receiving case, they may be dropped. Remands to state court, arbitration and similar endings should be looked at too.
- **What it does:** counts of cases by FJC `DISP`: 0 transferred, 1 remanded to state court, 11 remanded to a U.S. agency, 15 award of arbitrator, 16 stayed pending bankruptcy, 18 statistical closing, plus groups (remands; left for another forum = 0, 1, 11; all six). For each, the training vs holdout share and the two-proportion z-test from `02_data_checks.R` (FLAG if |z| > 3). This uses an outcome in the holdout, so counts only. Training only: docket mentions of sending a case to arbitration (compel / stay / refer ... arbitration), by `DISP`. Outputs: `checks/endings_1_split_balance.csv`, `endings_2_arbitration_by_disp.csv`.
- **Nothing is dropped yet;** the decision is Josh's after the check.
- **Tested** on fake data: planted transfers, remands, an arbitration award, statistical closings and an arbitration docket entry, on both sides. All were counted correctly; PASS.
- **Real run (28 Oct 2026):** FLAG, 8 of 9 rows balanced. Remanded to state court (DISP 1) is 3.45% of training vs 3.79% of the holdout (z = −4.35). Every other type and group is within |z| ≤ 3. The split is by consolidation group, so the case-level z-test may overstate the gap; this wasn't checked. 6,611 training dockets mention sending the case to arbitration (54% of DISP 15 cases, 11% of DISP 18).
- **Decision (Josh, 28 Oct 2026):** remands to state court stay counted as endings, as before, so the imbalance isn't a concern. No code change.

### 68. New script: `r/90_transfer_matching.R` (can transferred cases be followed?)
- **Why (Josh, 28 Oct 2026):** transferred-out cases are censored. If each could be matched to its receiving-district case, the full time to resolution could be followed.
- **What it does,** for training cases with `duration_status = 'transferred_out'`:
  1. **Receiving docket:** an early entry (first 10) of a case in another court mentions a transfer and the origin's case number (year and number; "1:16-cv-00023", "16-cv-23" and N.D. Ill.'s "16 C 23" all match).
  2. **Origin docket:** a transfer entry in the origin docket gives another case number that exists in another court.
  Both require the receiving case to be filed between 30 days before and 365 days after the transfer. An origin with more than one candidate is counted as ambiguous. Method 3 (FJC only) counts FJC transferred-in records with the same nature of suit filed 0–60 days after the transfer, as a measure of ambiguity (only if `fjc_idb_civil.parquet` has ORIGIN, NOS and FILEDATE).
- **Holdout:** holdout cases are never used as receiving cases, so all counts are lower bounds. A receiving case filed after 2017 is findable only if `cases.parquet` holds that year; the script prints the years it holds.
- **Outputs:** `checks/transfers_1_pool_years.csv`, `_2_summary.csv`, `_3_receiving_cases.csv`, `_4_by_origin_court.csv`, `_5_fjc_candidates.csv`, `_spotcheck.csv` (case IDs of up to 50 matched pairs, no names).
- **Tested** on fake data with 6 planted transfers: receiving-docket, origin-docket and "16 C" style matches were found. A holdout receiver and a receiver outside the window were not matched. A case with two receivers was counted as ambiguous. Not yet run on the real data.

### 69. New script: `r/02-g_data_checks_counsel.R` (where does `n_counsel`'s leakage come from?)
- **Why (Josh, 28 Oct 2026):** `n_counsel` counts every lawyer listing on the docket as SCALES collected it, usually after the case ended. This check splits it into parts, to see which grow with case length.
- **What it does (training cases only, by side and by duration band: 0–60, 61–120, 121–365, 366–730, over 730 days, transferred out):**
  - **Lawyers at collection:** distinct lawyer names on each side. A lawyer listed for several parties counts once; pro se listings aren't lawyers.
  - **Lawyers at filing:** those named in a docket entry within `filing_window_days` (7) of filing. A name matches when both its first and last word appear in the entry. The counsel table has no dates, so docket text is the only source.
  - **Added after filing:** at collection minus at filing.
  - **Terminated listings:** a counsel field says TERMINATED. SCALES has no separate field, so the script also reports which fields contain it.
  - **Pro hac vice listings:** `is_pro_hac_vice`, or a field says "pro hac vice".
  - **Listings for dismissed parties:** lawyers for a party with its own terminating date.
  - **Pro se plus lawyer:** the side has both a pro se listing and a lawyer.
  - **Case level:** docket entries about withdrawal or substitution of counsel.
  - **Spearman correlation with days to ending:** each count, for cases that ended in court.
  - **Check on the method:** how often each lawyer is named in the docket at all, by side and court.
  - **Check on the count:** how often `n_counsel` differs from the listings counted here (should be about 0).
- **Outputs:** `checks/counsel_1_fields.csv`, `_2_by_band.csv`, `_3_withdrawals.csv`, `_4_decomposition.csv`, `_5_correlations.csv`, `_6_match_rate.csv`, `_spotcheck.csv` (30 random training case IDs with counts). No names are printed or saved. DuckDB is limited to 24 GB, with a temporary spill folder, so it stays inside the batch job.
- **Tested** on fake data with planted cases. Every count matched what was planted:
  - one lawyer listed for two plaintiffs
  - lawyers named on day 0–2 (at filing) vs days 30–100 (later)
  - a "TERMINATED: date" listing in `bar_status`
  - a pro hac vice listing with a middle initial and "Jr."
  - a lawyer for a dismissed defendant
  - a pro se plaintiff who later had a lawyer
  - a withdrawal entry
  - an intervenor's lawyer counted as "other"

  The count-mismatch check caught a fake `n_counsel`. Not yet run on the real data.

### 70. `n_counsel` out of main; representation measured only where a lawyer appeared; XGBoost (07-c)
- **Decisions (Josh, 28 Oct 2026), after `02-g_data_checks_counsel.R`:**
  - **`n_counsel` is out of main: too leaky.** In 02-g, defense lawyers added after filing correlate 0.454 with days to ending, while defense lawyers at filing correlate −0.007. It stays in the sensitivity set.
  - **Keep defense firm information, but only where a lawyer appeared.** "No counsel listed" is folded into a common category, so it can't be picked out.
  - **Plaintiffs keep `plaintiff_firm_cases` as it is,** with "pro se / no counsel" as its own level, because plaintiff pro se is mostly known at filing. An earlier version of this change folded it into "1–10 cases"; that wasn't what Josh meant, so it was removed before anything ran.
  - **Bring back a pro se defendant variable.**
  - **Merge** defense "headcount not given" with "rank 181–200".
- **`r/00_sample.R` (section 7b), two new columns.** The originals are unchanged.
  - `defendant_firm_appeared`: `defendant_firm_rank`, with "no counsel listed" folded into "not in list", and "rank 181–200" merged with "large-firm list, headcount not given" into "rank 181–200 or headcount not given".
  - `defendant_pro_se`: "yes" if FJC `PROSE` is 2 (defendant) or 3 (both); "no" if it's 0 or 1; otherwise "not recorded" or "no FJC record".
  - **Known limits** (discussed before deciding):
    - The ranked defense levels still need a lawyer to have appeared, so the leak shrinks but doesn't vanish.
    - The new baseline mixes defended and undefended cases.
    - `defendant_pro_se` carries some of the information that was folded away.
- **New `r/covariate_sets.R`:** one place for the sets, now sourced by 06, 07-a, 07-b and 07-c.
  - `main`: no `n_counsel`. `plaintiff_firm_cases` as before, plus `defendant_firm_appeared` and `defendant_pro_se`.
  - `main_plus_counsel`: main + `n_counsel`. This replaces `main_no_counsel`, so the comparison now shows what `n_counsel` would add.
  - `sensitivity`: main + `judge_group`, `senior_judge_at_filing`, `any_referral`, `defendant_firm_rank`, `pro_se` and `n_counsel`.
- **Other scripts:**
  - `05_feature_selection.R`: the two new variables are added to its list (37 covariates).
  - `06`: now takes its lists from `covariate_sets.R`.
  - `07-a` and `07-b`: use `make_sets()`. The headlines report main_plus_counsel minus main.
  - `DATA_DICTIONARY.md`: Model column updated, two new rows. Their counts are derived from the 25 Oct counts and will be confirmed by the overnight 05.
- **New `r/07-c_xgboost.R`:** XGBoost for log duration and for ended within 60 / 120 days, for the same three sets.
  - 5-fold cross-validation within training. Early stopping uses a further 10% of each fold's training part, so a case's own fold is used only for scoring.
  - Settings: learning rate 0.05, depth 6, minimum leaf weight 10, 80% row and column subsampling, at most 3,000 trees, stopping after 50 without improvement.
  - Importance is gain, from one model on all training cases with the median number of trees, added up over each variable's one-hot columns.
  - Outputs: `models/xgb_summary.csv`, `xgb_<outcome>_<set>_importance.csv`, `xgb_<outcome>_importance.png`.
  - Needs `install.packages("xgboost")` on FarmShare. It works with xgboost 1.x to 3.x, where the validation argument changed name.
- **New `r/run_overnight.sh`:** runs 05 → 06 → 07-a → 07-b → 07-c as one 12-hour batch job. A failed script doesn't stop the rest.
- **Tested on fake data:**
  - The recode rules were checked on planted values: every fold and merge, PROSE 0/1/2/3/−8, and no FJC record.
  - 05, 06, 07-a and 07-b ran with the new sets.
  - 07-c ran on 5,200 synthetic cases with planted effects. It found arrival route and defense firm as the top variables, and showed the gain from a planted `n_counsel` effect (+0.18 R²).
  - A 50-case set too small to grow any tree no longer crashes. Its importances come out as 0.
  - xgboost 3.2.1 was installed in the local test library for this, with Josh's OK.
- **Not yet run on the real data.**

### 71. Saved forests; new `r/07-d_interactions.R` (step 1: do interactions matter?)
- **Why (Josh, 29 Oct 2026):** before choosing interaction terms for the OLS, lasso and quantile regressions, check whether interactions matter at all. Build the steps that find pairs (2–4) **only if step 1 shows a meaningful gain**.
- **`07-a` and `07-b`:** now save the fitted forests (`save_models <- TRUE`). Files: `models/rf_<outcome>_<set>.rds` and `models/short_<cutoff>d_<set>.rds`. 07-b's forests are now stored (`write.forest`) so they can be saved. These files are large, about 1 GB each for 07-a, and stay on FarmShare.
- **New `07-d_interactions.R`, step 1 (the depth check):**
  - XGBoost is refitted with trees of depth 1, 2 and 6, using the same folds and settings as 07-c, for log duration and ended within 60 / 120 days, main set. Depth 6 reproduces 07-c's main model.
  - Depth 1 is additive (no interactions); depth 2 allows two-way interactions.
  - Each gap (2 − 1, 6 − 2, 6 − 1) is measured fold by fold, with its standard error across folds and the number of folds where it was positive.
  - The tree cap is higher for shallow trees (10,000 at depth 1, 6,000 at depth 2). `hit_cap` flags any model that reached it.
  - Outputs: `models/interactions_1_depth_check.csv`, `interactions_1_depth_gaps.csv`.
- **New `r/xgb_helpers.R`:** 07-c's data reading, folds, design matrix and early-stopping fit, moved here so 07-c and 07-d fit models the same way. 07-c's results are unchanged.
- **`run_overnight.sh`:** now takes an optional list of scripts, e.g. `sbatch run_overnight.sh 07-a_random_forest 07-b_short_case_forest 07-d_interactions`. With no list it runs 05 → 07-c as before.
- **Tested on fake data (5,200 synthetic cases):**
  - A planted interaction (a big-firm effect only in removed cases) gave a two-way gap of +0.297 R², about 38 standard errors, positive in 5 of 5 folds.
  - Effects planted additively on the log scale gave gaps of about 0 or slightly negative.
  - Effects planted additively in *days* showed a real two-way gap (+0.045) on the log scale. Whether something counts as an "interaction" depends on the scale of the outcome.
  - 07-c still ran after the refactor. The saved forests from 07-a and 07-b load, with their trees stored.
- **Not yet run on the real data.**

### 72. `plaintiff_firm_cases`: "no firm listed" counts as "1–10 cases"; "no defendant listed" and "diversity, not recorded" stay
- **Why (Josh, 29 Oct 2026):** he reviewed the variables whose missing-type values had no decision on record.
  - **"No firm listed"** (a plaintiff lawyer is listed but no firm is named; 18,988 training cases) is to be treated as the smallest firm group.
  - **"No defendant listed"** (2,377) may carry information, so it stays its own category in `first_defendant_type`, `defendant_firm_rank` and `defendant_firm_appeared`. No code change.
  - **`diversity_residence` "diversity, not recorded"** is disregarded: it stays its own category, with no special treatment. No code change.
- **`r/00_sample.R` (section 7a recodes):** `plaintiff_firm_cases` "no firm listed" becomes "1–10 cases" in the analysis views. It's added to `feature_recodes`, only when the features are present. `case_features.parquet` is unchanged.
- **Effect:** `plaintiff_firm_cases` now has 6 levels. "1–10 cases" becomes about 82,061 training cases (30.6%), from the 25 Oct counts. `02-d_data_checks_prose.R` no longer has a separate "lawyer, no firm listed" group, because those cases now count as "lawyer with firm".
- **`DATA_DICTIONARY.md`:** `plaintiff_firm_cases` row and counts updated, and the decision noted on the `diversity_residence` row.
- **Tested** on fake data: planted "no firm listed" cases became "1–10 cases", and "11–20 cases", "1–10 cases" and "pro se / no counsel" were unchanged. 05 ran.
- **Still undecided** (from the same review): `jury_demand` "(NA)" (1,509), `first_plaintiff_type` "no plaintiff listed" (2,016), and FJC −8 or blank folded into "no" for `class_action_alleged` and `in_forma_pauperis`.

### 73. New script: `r/02-h_data_checks_missing.R` (spot check: "no plaintiff listed" and jury demand (NA))
- **Why (Josh, 29 Oct 2026):** these two missing-type categories are still undecided (change 72). The check shows what they are before deciding.
  - "No plaintiff listed": 2,016 training cases.
  - `jury_demand` "(NA)": 1,509 training cases.
- **What it does (training cases only):** each group compared with the rest:
  - FJC plaintiff pro se, IFP, removed, mean parties and defendants, median days, share ended within 60 days, share transferred out.
  - The 15 largest courts, natures of suit, years, arrival routes and jurisdictions, with each value's share of the group vs of all training.
  - For "no plaintiff listed": the party roles and party types those cases do have, and how many have no parties at all.
  - For jury (NA): a cross-tab with the FJC's own `JURY` field, if the FJC file has it.
  - For both: what the first docket entry is (complaint, notice of removal, transfer, petition or application, miscellaneous case, motion, subpoena or judgment registration, other), classified by keyword. No docket text is saved.
- **Outputs:** `checks/missing_1_summary.csv`, `_2_<court|nature_suit|year_dir|arrival_route|jurisdiction>.csv`, `_3_plaintiff_roles.csv`, `_4_jury_fjc.csv`, `_5_first_entry.csv`, `missing_spotcheck.csv` (25 random cases per group: case ID, court, nature of suit, filing date, days, parties, jury fields, first-entry type, party roles; no names).
- **Tested** on fake data with planted cases: both groups, a case in both, and an FJC `JURY` column with P / N / −8. Counts, the cross-tab, the first-entry types (complaint, notice of removal, no entries) and the spot-check file all matched what was planted. Not yet run on the real data.

### 74. New script: `r/02-i_check_cause_exclusion.R` (balance if cause 33:2701 is cut)
- **Why (Josh, 30 Oct 2026):** 02-h found that most "no plaintiff listed" cases, 1,501 of 2,016, are in E.D. La.
  - Nature of suit: 893 Environmental Matters or 340 Marine.
  - Parties labelled "requesting", "objecting" and "interested" party.
  - Nearly all of the jury demand "(NA)" cases are the same batch, and the FJC records "no jury demand" (N) for every one of the 1,509.
  - Josh looked at them: they appear to be Deepwater Horizon proceedings, not representative.
  - Before deciding, he asked whether cutting cause 33:2701 (Oil Pollution Act) from the population keeps training and holdout balanced.
- **What it does:** for the candidate, and for other ways of drawing the group, the number and share of training vs holdout cases removed, with the z-test from `02_data_checks.R`. The other ways are: 33:2701 in E.D. La. only, 33:2701 elsewhere, E.D. La. "no plaintiff listed", E.D. La. "no plaintiff listed" with another cause, and jury demand "(NA)". Covariates only, no outcomes. Training only: the courts and natures of suit of the 33:2701 cases.
- **Outputs:** `checks/cause_exclusion_1_balance.csv`, `cause_exclusion_2_where_training.csv`.
- **Nothing is excluded yet;** that's Josh's decision after the check.
- **Tested** on fake data with planted 33:2701 cases on both sides, in and out of E.D. La., with and without a plaintiff. Every count matched the planted totals. Not yet run on the real data.

### 75. New script: `r/02-j_data_checks_plaintiff_fill.R` (can "no plaintiff listed" cases get a plaintiff?)
- **Why (Josh, 30 Oct 2026):** "no plaintiff listed" is messy, and plaintiffs seem to exist on many of these cases. Josh means to drop the jury demand "(NA)" cases (the Deepwater Horizon batch, 02-h and 02-i). For the rest, he asked to try filling the plaintiff from the FJC plaintiff name, then from the case name, and to see what's left.
- **A diagnostic only:** nothing in the sample changes.
- **Steps (training cases only):**
  - **0.** Leave out the jury demand "(NA)" cases.
  - **1.** Fill from FJC `PLT`, the FJC's first plaintiff name. Blank, −8 and similar placeholders count as empty.
  - **2.** If still empty, fill from SCALES `case_name`: the text before " v. ", " v ", " vs. " or " vs ". Captions starting "In re", "In the matter of" and similar are counted separately: they have no plaintiff.
  - Each filled name gets an entity type with the same rules as `first_plaintiff_type`. `entity_sql` is read straight from `01_build_features.R`, so the two can't drift apart.
- **How far to trust each source:** on cases that do have a SCALES plaintiff, the share where each source gives the same entity type as SCALES.
- **Still missing:** their party roles, each marked as mapped to a side or not (the side rule from 01, unmapped first), how many have no parties at all, and their natures of suit.
- **"In re" count (added at Josh's request):** every training case whose case name starts "In re", "In the matter of" and similar. Split by: SCALES lists a plaintiff, jury "(NA)" left out, the FJC has a plaintiff name, or still missing. Also by nature of suit (largest 20).
- **Outputs:** `checks/plaintiff_fill_1_steps.csv`, `_2_types.csv`, `_3_agreement.csv`, `_4_unmapped_roles.csv`, `_5_nature_suit.csv`, `_6_in_re.csv`, `_spotcheck.csv` (up to 40 still-missing case IDs). No names are printed or saved.
- **Tested** on fake data with planted cases. Every case landed in the planted step:
  - a jury "(NA)" case, left out
  - an FJC name ("ACME CORP" → business)
  - an FJC "−8" with a caption ("John Smith v. City of Chicago" → individual)
  - an "In re" caption
  - a case with nothing and no parties

  Agreement came out as planted: 50% for FJC names (one deliberate mismatch), 100% for case names, including "vs." and "v" without a period. Not yet run on the real data.
- **To revisit afterwards (Josh):** the `n_plaintiffs` count. A filled name gives the first plaintiff only, so these cases would still count 0 plaintiffs.

### 76. Plaintiff fill; drop jury demand blank and cases with no plaintiff anywhere
- **Decisions (Josh, 30 Oct 2026), after 02-h, 02-i and 02-j:**
  - **Drop** the jury demand "(NA)" cases (1,509 training, 372 holdout; balanced, z = 0.24 in 02-i). These are almost all the Deepwater Horizon batch in E.D. La.
  - **Drop** the "no plaintiff listed" cases that no source can fill: 54 training in 02-j, about 41 listing only defendants plus about 13 miscellaneous proceedings and "In re" matters, including two "2255" motions.
  - **Fill** the rest: case name first, then the FJC plaintiff name. Set `n_plaintiffs` to 1, add 1 to `n_parties`, and flag the filled cases.
- **`r/00_sample.R`, new section 5b:**
  - The old `analysis_cases` view is now `analysis_cases_all`.
  - **`plaintiff_fill`:** for every case with `first_plaintiff_type` = "no plaintiff listed", the fill name and its source. The name is taken from the case name (before " v. " / " vs. "), unless the caption is "In re …" or similar; otherwise from FJC `PLT`, where blank and −8 are empty.
  - **Entity type:** from `entity_sql`, read from `01_build_features.R`. 01 is left unchanged, because editing it would make the features checksum report "out of date".
  - **`population_drops`:** "jury demand blank" (SCALES `jury_demand` is null) and "no plaintiff found" (no fill), with jury first where both apply. Switches: `drop_jury_na`, `drop_no_plaintiff`.
  - **`analysis_cases`:** = `analysis_cases_all` minus `population_drops`. The rules use covariates only and apply to both sides. The split isn't redrawn.
- **Section 7a:** for filled cases, `first_plaintiff_type` gets the fill's entity type ("name not recorded" if the name has no letters), `n_plaintiffs` = 1, and `n_parties` + 1. `analysis_fjc` gains `plaintiff_from_fill`.
  - Not changed: `plaintiff_firm_cases` still says "no plaintiff listed" for filled cases, because there's no counsel data for them. Josh's call whether to relabel it.
- **The status line** printed by every script now reports the drops.
- **`r/02_data_checks.R`:** a PASS/FLAG line and `presplit_missing_data_drops_balance.csv` with the training vs holdout counts and z-test for each drop reason.
- **`DATA_DICTIONARY.md`:** rows for `n_parties`, `n_plaintiffs`, `jury_demand` and `first_plaintiff_type`. Their counts update at the next 05 run.
- **Tested** on fake data with planted cases on both sides. The planted cases were:
  - a jury-blank case in training and another in the holdout
  - FJC-only, caption-only, and caption plus a different FJC name (the caption won: "Widget Corp" → business)
  - a holdout case with a "vs" caption
  - an "In re" case with no FJC name, and two cases with nothing

  Results:
  - The 5 drops and 4 fills matched what was planted, with `n_plaintiffs` 1 and `n_parties` + 1. Untouched cases were unchanged.
  - 02 printed PASS with the balance table. 05, 07-a and 07-b ran.
  - The old fake projects, with no case name or FJC `PLT`, still run with nothing filled or dropped.
- **Re-run needed:** 02, then 05 → 07 (`run_overnight.sh`), then the dictionary counts.

### 77. New script: `r/07-e_interaction_pairs.R` (interaction steps 2-4: which pairs, what they look like, do they help a regression)
- **Why (Josh, 31 Oct 2026):** 07-d's depth check (change 71) showed two-way interactions add about 0.065 R² for log duration and about 0.02-0.03 AUC for the ended-within-60/120-day outcomes, all in 5 of 5 folds. These are the steps change 71 held back until that was known.
- **Training cases only; main set; the same folds as 07-c and 07-d.** All three outcomes by default.
- **Step 2, which pairs:** one depth-2 XGBoost model per outcome (each tree is one variable or one pair), with early stopping on 10% of the training cases. For a sample of 5,000 cases, XGBoost's SHAP interaction values split each prediction into a part per variable and a part per pair, with one-hot columns added up to their variable. A pair's strength is the average size of its part. Ranks in two random halves of the sample show whether the ranking is stable.
  - Outputs: `interactions_2_pairs.csv`, `interactions_2_summary.csv` (main-effect vs pair totals), `interactions_2_top_pairs.png`.
- **Step 3, what the top 6 pairs look like:** a grid of the two variables' levels (8 most common categories plus "other"; counts in up to 5 bins). Each cell has the model's mean interaction part, the raw mean outcome, and the raw departure from the two variables simply adding up. Cells under 30 cases are flagged.
  - Outputs: `interactions_3_shapes.csv`, `interactions_3_<outcome>.png` (heat maps, each panel on its own colour scale, printed in the title).
- **Step 4, do they help a regression:** 5-fold cross-validated OLS on the main set (counts as log(1 + count)), with no interactions, with each top pair added alone, and with all 6 together. Each pair is entered as the crossed lumped levels. The yes/no outcomes use a linear probability model scored by AUC and Brier skill. Gaps against the additive OLS have fold-to-fold standard errors. 07-d's XGBoost rows are shown for comparison.
  - Output: `interactions_4_regression_check.csv`.
  - The pairs are chosen from the same training cases, so the gains are slightly optimistic. The holdout is untouched.
- **`07-d_interactions.R`:** a header line pointing to 07-e. Nothing else changed.
- **Tested on fake data (about 4,400 synthetic cases), with the 07-d test's three planted patterns:**
  - Interaction only (a big-firm effect only in removed cases): step 2 ranked that pair first, with 97% of all pair strength and rank 1 in both halves. Adding it to the OLS raised R² by 0.29 (35 standard errors, 5 of 5 folds); the other pairs added about 0.
  - Effects additive in *days*: the same pair came first but weaker (R² +0.046 on the log scale), as in 07-d's test.
  - Effects additive on the log scale: pair strength near 0, and no OLS gain.
  - For the 120-day outcome, AUC didn't rise with the planted pair, because the additive model already ranked those cases last; Brier skill did rise (0.08 to 0.14). In the log-additive test Brier skill also rose (0.44 to 0.50) with no true interaction, since a linear probability model can't bend; read the yes/no step 4 rows with that in mind.
- **Not yet run on the real data.**

### 78. `DATA_DICTIONARY.md`: counts refreshed from the 31 Oct 2026 run of `05`
- **Why (Josh, 31 Oct 2026):** update the dictionary with the latest information.
- **Source:** `misc/run_2026-10-30/feature_selection/` (`fs_covariates.csv`, `fs_levels.csv`, `fs_high_pairs.csv`), the first `05` run after the change 76 drops and fill.
- **Every count, smallest level and % missing** now uses the 266,444 training cases (1,563 fewer than before: 1,509 with jury demand blank, 54 with no plaintiff anywhere). The notes saying "the next 05 run will update them" are gone.
- **What changed besides the counts:**
  - `first_plaintiff_type`: "no plaintiff listed" is gone; "name not recorded" (3) is new and added to section 4.
  - `plaintiff_firm_cases`: "no plaintiff listed" is now the 468 filled cases. Added to section 4 (relabel is Josh's call).
  - "No defendant listed" fell from 2,377 to 879; the 5th Circuit from 30,122 to 28,601 (mostly the Deepwater Horizon cases).
  - `cause_title` blank fell from 1.4% to 0.7% (1,766 "(no cause)" cases), because the counts now include the change 65 fill. The dictionary now warns that `lm()` / `glm()` / `rq()` drop those rows unless the blank is recoded. `cause_group` has 200 levels (201 before).
  - New near-duplicate pairs listed: `pro_se` / `defendant_pro_se` and `defendant_firm_rank` / `defendant_firm_appeared` (1.0, by construction), court and city / `any_referral` (0.76).
  - New item 7 in section 3 on the change 76 drops.
- **The previous version is kept** as `DATA_DICTIONARY_2026-10-30.md`, unchanged except for a first line saying it's superseded. `.gitignore` now lists `DATA_DICTIONARY_*.md`, so dated copies stay off GitHub.
- No code changed.

### 79. `senior_judge_at_filing` renamed `judge_type`
- **Why (Josh, 31 Oct 2026):** the variable also records magistrate judges (and territorial courts, unassigned cases and so on), not just senior status.
- **Where:** `00_sample.R` renames the column as it reads `case_features.parquet`, so every script sees `judge_type`. `02_data_checks.R`, `02-b_data_checks_judges.R` (a comment), `05_feature_selection.R`, `covariate_sets.R` (still sensitivity only), `EXPLAINER.md` and `DATA_DICTIONARY.md` use the new name. Earlier entries in this log keep the old name.
- **`01_build_features.R` is not changed**: it still builds the column as `senior_judge_at_filing`. 00 checks 01's checksum to tell whether `case_features.parquet` is out of date, so editing 01 would make every script warn "OUT OF DATE ... Re-run 01". (A first version of this change did edit 01; it was reverted the same day, before upload.) 00 renames whichever name it finds, so a later rebuild is fine either way.
- The values and the variable's definition are unchanged.
- **Tested** on fake data: 02 and 05 ran, `fs_covariates.csv` lists `judge_type`, and the unchanged 01 raises no out-of-date warning.

### 80. New script: `r/02-k_check_fold_stability.R` (are the cross-validation folds the same every run?)
- **Why (Josh, 31 Oct 2026):** `xgb_training_data()` in `xgb_helpers.R` (used by 07-c, 07-d and 07-e) reads the training cases with no `ORDER BY` and assigns folds by shuffling rows in the order DuckDB returns them. `train_fjc` is built from several joins, so nothing guarantees the same order between runs, machines or thread counts. If the order changes, so do the folds, and comparisons *between* scripts weren't on identical folds. Comparisons within one script (07-d's depth gaps, 07-e's step 4) are unaffected.
- **What it does:** calls the real `xgb_training_data()` 4 times, each in a fresh DuckDB connection with `00_sample.R` re-run: twice with DuckDB's default thread count (which depends on the machine), then with 4 threads and 1 thread. Each time it reads 07-c's column list (all three sets) and 07-d/e's (main only). It compares row order and folds with run 1, and 07-d/e's folds with 07-c's. Cases are matched by their values, since the query doesn't read `ucid`.
  - Output: `checks/fold_stability.csv` (`same_order`, `pct_same_fold`: 100 = identical folds, about 20 = effectively reshuffled), and a PASS/FLAG line.
- **Tested** on fake data (49 training cases): PASS as is. With run 3's rows put in random order: FLAG, run 3 only, `pct_same_fold` 24–33% (about the 20% expected by chance), other runs 100%.
- **Not yet run on the real data.** If it FLAGs, a fix would assign folds from each case's `ucid` instead of row order; that would change 07-c/d/e's folds slightly on their next run.

### 81. FJC `CLASSACT` and `IFP`: −8 means "no" (decision recorded; explainer corrected)
- **Why (Josh, 31 Oct 2026):** the record was inconsistent. Change 33 built `class_action_alleged` and `in_forma_pauperis` with −8 read as "no", but change 72 listed folding −8 into "no" as still undecided. `EXPLAINER.md` also said in one place that −8 "usually means missing, but in `IFP` it means 'not in forma pauperis'", which implied −8 is missing for `CLASSACT`, while another bullet read it as "no class action alleged".
- **Decision:** in `CLASSACT` and `IFP`, −8 means **no**. Neither field has a separate code for no: in matched cases `CLASSACT` is 1 in 3.4% and −8 in 96.6% (`check_fjc_missing.csv`), so reading −8 as missing would leave the variable almost entirely missing. This settles the open item in change 72.
- **`EXPLAINER.md`:** both bullets now say −8 means no for `CLASSACT` and `IFP`. The general note that −8 usually means missing is kept for other FJC fields.
- **No code change:** `00_sample.R` already codes anything other than 1 (`CLASSACT`) or "FP" (`IFP`) as "no".

### 82. Filled plaintiffs: "no plaintiff listed" firm counts as "1–10 cases"; "name not recorded" plaintiff counts as "individual"; no other rare-category merges
- **Why (Josh, 31 Oct 2026):** two open items from changes 76 and 78, and the rare-category list in `DATA_DICTIONARY.md` section 4.
- **`00_sample.R`, section 7a recodes** (rules, applied to training and holdout alike):
  - `plaintiff_firm_cases` "no plaintiff listed" becomes **"1–10 cases"**, the smallest firm group, as "no firm listed" already does (change 72). After the change 76 drops these are only the 468 training cases whose plaintiff was filled from the case name or FJC name; they have no counsel data.
  - `first_plaintiff_type` "name not recorded" (a plaintiff name with no letters; 3 training cases, all filled) becomes **"individual"**, as digits-only defendant names do (change 56). Josh chose "individual" over "other organization" or the smallest category.
  - `plaintiff_from_fill` still marks the filled cases.
- **Decision:** no other merges from `DATA_DICTIONARY.md` section 4. The rare categories (arrival route, nature of suit, cause title, diversity pairs, territorial courts, and so on) stay as they are.
- **Side effect:** `02-d_data_checks_prose.R` treated "no plaintiff listed" as unknown representation; the 468 filled cases now count there as "lawyer with firm". 02-d is a past diagnostic and isn't rerun by default.
- **`DATA_DICTIONARY.md`:** both rows, their counts (derived from the 31 Oct counts; the next 05 run will confirm them), section 4 marked done, and the decision noted.
- **Tested** on fake data with planted cases: two filled cases with firm "no plaintiff listed" became "1–10 cases"; a filled case whose caption name is digits only, and a non-filled "name not recorded" plaintiff, became "individual"; a planted "no firm listed" still became "1–10 cases"; pro se plaintiffs and other cases were unchanged. 02 and 05 ran.

### 83. `07-e_interaction_pairs.R`: saves each outcome as it finishes; one job per outcome; short_120 left out
- **Why (Josh, 31 Oct 2026):** the first real run (job 1918104, 8 CPUs, 4-hour limit) timed out with nothing saved, because the CSVs and plots were only written at the end. Step 2 is the slow part: XGBoost's SHAP interaction values repeat the calculation for each of the about 500 one-hot columns. From the log (5,000 sampled cases):
  - log_duration: 258,847 cases, 507 columns, 4,680 trees; SHAP about 5 minutes per 250 cases, about 1 h 40 min in all; steps 3–4 under a minute. Finished; its top pairs and regression check were printed to the log.
  - short_60: 8,128 trees; about 11 minutes per 250 cases, so about 3 h 40 min. Stopped at 3,000 of 5,000.
- **Changes:**
  - Outputs are written per outcome as soon as that outcome is done: `interactions_2_pairs_<outcome>.csv`, `_2_summary_`, `_2_top_pairs_` (PNG), `_3_shapes_`, `_3_heatmaps_` (PNG), `_4_regression_check_`. The combined files of change 77 are gone.
  - Outcomes can be named after the script, e.g. `Rscript 07-e_interaction_pairs.R short_60`, so each runs as its own job. An unknown name stops with a message.
  - **short_120 is left out by default** (Josh). It can still be named.
  - Guards: a fold that can't be scored (no short cases in it) gives NA instead of stopping step 4, and an outcome where no pair has any strength still draws its chart. Both came up only on tiny fake data.
  - Header: real run times, and up to 6 hours per outcome.
- **Tested** on fake data: the planted-interaction and log-additive tests from change 77 give the same results, written per outcome; a run naming `short_60` writes only short_60's files; no name runs log_duration and short_60; an unknown name stops.

### 84. Cross-validation folds fixed by consolidation group, the same in every run
- **Why (Josh, 1 Nov 2026):** the first real run of `02-k_check_fold_stability.R` FLAGged. In every comparison but one, only about **20%** of cases kept their fold, exactly what chance gives with 5 folds. So DuckDB returned the training rows in a different order every run, even with the same settings, and since folds were dealt out by row position, every run of 07-c, 07-d and 07-e drew a fresh random split. Only with 1 thread did the two column lists match. The order also changed what was drawn by row position: the 07-e log_duration model stopped at 4,680 trees in one run and 9,060 in the next, and the second run timed out.
- **`xgb_helpers.R`, `xgb_training_data()`:**
  - Rows are sorted by `ucid`, so the early-stopping sets and 07-e's SHAP sample are the same every run.
  - Each case's fold comes from an MD5 hash of its **consolidation group** key plus the seed (226). Groups are defined as in `03_holdout.R`: court plus the lead case's number for a lead case and its members; any other case is its own group. A lead case and its members now share a fold, as they share a side of the holdout split.
  - The hash scrambles the whole key, so folds are effectively random but fixed; another seed gives another split. Fold sizes are close to, not exactly, equal; they're printed. The real training data has about 393,000 groups, the largest 1,136 cases.
  - The returned data now includes `ucid` (not used as a covariate).
- **Effect:** 07-c, 07-d and 07-e results so far were each on their own random split. They need rerunning to share folds. Within-script comparisons (07-d's depth gaps, 07-e's step 4) were valid before and still are.
- **`02-k`:** header notes the first result. Rerun it to confirm PASS.
- **Tested** on fake data: 02-k PASS, including with the rows planted in random order (which FLAGged before); a lead case and its two members got the same fold; seed 227 matched seed 226's folds for 16% of cases (about 20% expected by chance); 07-d's and 07-e's planted-interaction tests gave the same results as before. In the synthetic 5,000-case test, folds were uneven (895–1,193) because the test copies one consolidated group 100 times.

### 85. Regression specification: interactions and counts (decision; no code yet)
- **Decided (Josh, 1 Nov 2026),** for the OLS of log duration and the quantile regressions of duration, after 07-e:
  - **Interactions:** `nature_suit` × `plaintiff_firm_cases` and `nature_suit` × `jurisdiction`, **with all levels** (no lumping). In 07-e step 4 (lumped to the 8 most common levels) they added +0.0054 and +0.0035 cross-validated R² for log duration, each positive in 5 of 5 folds. The other four top pairs are left out.
  - **Counts:** log of `n_plaintiffs` and of `n_defendants`; ~~`n_parties` left out~~ — revised the same day: `n_parties` stays, as a log (change 86).
- **Notes for building it:**
  - `n_defendants` is 0 for the 879 "no defendant listed" cases, so the log needs log(1 + count) or a separate term for zero.
  - `n_parties` also counts parties who are neither plaintiff nor defendant (intervenors, third parties, interested parties), so leaving it out drops that information.
  - The interactions were ranked and tested on the log scale; on the days scale used for quantile regression, effects that add up on the log scale can look like interactions and vice versa (change 71's test).
- Not yet built.

### 86. New `model_spec.xlsx`: which covariates go into which regression models
- **Why (Josh, 1 Nov 2026):** a sheet to set the regression specification before the scripts are written.
- **Decisions recorded in it:**
  - `n_parties` **stays, as a log** (revises change 85), with `n_plaintiffs` and `n_defendants`.
  - **Quantile regression leaves out the interactions.** The OLS / ridge / group lasso of log duration includes `nature_suit` × `plaintiff_firm_cases` and `nature_suit` × `jurisdiction`, all levels (change 85).
  - **Two runs:** without the sensitivity variables, and with them.
- **The sheet** (project folder, sheet "Model spec"): one row per covariate, plus the two interactions. Columns: set (main / sensitivity, with the 6 sensitivity rows grouped at the end), type, leakage tier, description, **Log?** (counts only, for the squared-error models), and **include?** for three model families: duration OLS / ridge / group lasso, duration quantile regression, and the short-case logistic models. Counts at the top give the number of variables in each family for each run. A "Legend" sheet explains it.
  - Josh asked for one duration column; it's split into OLS-type and quantile columns because the interactions differ between them.
- **Defaults Claude filled in, not decided by Josh** (marked in the sheet): every main and sensitivity variable is "Yes" in every model family; `n_counsel` is logged like the other counts; the interactions' short-case cells are blank (not decided).
- **Noted in the sheet:** in a regression, two sensitivity variables overlap main ones because each main variable is built from them: `defendant_firm_rank` / `defendant_firm_appeared` and `pro_se` / `defendant_pro_se`.
- Not code; no scripts read it yet.

### 87. `model_spec.xlsx`: Josh's short-case choices
- **Josh's edits (1 Nov 2026):**
  - **Short-case interactions** (logistic, ended within 60 days): `nature_suit` × `plaintiff_firm_cases`, `nature_suit` × `jurisdiction`, and three short-case-only pairs: `cause_group` × `arrival_route`, `jury_demand` × `arrival_route`, `nature_suit` × `in_forma_pauperis`. None of the three goes into the duration models.
  - **Short-case sensitivity only:** `has_related_case`, `consolidation_role`, `tro_pi_motion_60d` and `amicus` are left out of the short-case run 1 and added in run 2. They stay in the main set for the duration models.
  - **Left out of every model:** `defendant_firm_rank` and `pro_se` (the sensitivity versions of `defendant_firm_appeared` and `defendant_pro_se`), which removes the overlap noted in change 86.
- **Claude's tidying (no choices changed):** leakage tier and description for the three new interaction rows, with their 07-e step 4 gains; notes updated; the run 2 counts at the top now include "Sensitivity only"; the short-case drop-down allows "Sensitivity only"; a legend line explaining it. Josh's version before the tidying is kept in the scratchpad.
- **Counts:** duration OLS 29 (run 1) / 33 (run 2); quantile 27 / 31; short-case 28 / 36.

### 88. `model_spec.xlsx`: logs in every model; two more interactions
- **Josh's answers (1 Nov 2026):**
  - "Sensitivity only" in the short-case column means left out of run 1, added in run 2.
  - The short-case column covers plain, ridge and lasso logistic regression.
  - **Counts are logged in the logistic models too.** With change 85 (logs of the counts for the OLS and the quantile regression), the Log? column now applies to every model.
  - **`n_counsel` is logged** (was Claude's default).
  - **New interactions:** `n_parties` × `n_defendants` (the product of the two logs) in every run of the OLS-type duration models and the short-case models, not quantile; `arrival_route` × `defendant_firm_appeared` in the short-case run 2 only, because it may be leaky.
- **Counts:** duration OLS 30 (run 1) / 34 (run 2); quantile 27 / 31; short-case 29 / 38.
- **Still open:** a minimum cell size for the unlumped interactions in the plain logistic model.

### 89. Logs in every model, including the quantile outcome; logistic cell-size rule; dictionary section 5 (interactions)
- **Josh (1 Nov 2026):**
  - **Logs in everything, for consistency:** the quantile regressions model **log(1 + duration)**, not days (this revises change 85). Counts were already logged in every model (change 88). A predicted quantile of log duration converts exactly to days.
  - **Plain logistic interactions:** a cell gets its own term only if it has **at least 10 short and 10 non-short** training cases. Ridge and lasso keep every cell.
  - That rule counts cells on the **full training data, across folds**, which the dictionary now flags in bold. Strictly, it uses outcomes of cases that a fold is predicting, so the plain logistic's cross-validated scores are slightly optimistic.
  - **No separate main + `n_counsel` model:** `n_counsel` is in the sensitivity run only.
- **`DATA_DICTIONARY.md`:**
  - New **section 5, Interactions**: each interaction by model family and run, how it's built, its 07-e gain, the cell rule with the bold flag, and the outcomes.
  - The **Model** column now follows `model_spec.xlsx`: counts "logged"; `has_related_case`, `consolidation_role`, `tro_pi_motion_60d` and `amicus` main for duration and sensitivity for short-case; `pro_se`, `defendant_firm_rank`, `circuit`, `city`, `cause_title` and `is_consolidated` "not used"; `n_counsel` sensitivity, with no separate model. The "Where the numbers come from" note on Model and the near-duplicate-pairs note are updated.
- **`model_spec.xlsx`:** quantile column header (log duration), the cell rule on each short-case interaction, and legend lines 7 and 9.
- **Not changed:** the 07-a, 07-b and 07-c tree scripts still also fit a main + `n_counsel` set (`main_plus_counsel` in `covariate_sets.R`). Josh: keep it there; the dictionary notes it (Model note and the `n_counsel` row).

### 90. Regression scripts: decisions before writing them
- **Josh (1 Nov 2026):**
  1. Log-duration models use cases that **ended in court** (as the trees do); the short-case models use the 60-day sample (264,161 training cases).
  2. **No 120-day outcome** in the regressions.
  3. Columns are built from all training cases; a level absent from a fold's training part gets coefficient 0 (predicted like the reference level).
  4. **Reference level:** each category's most common level (OLS, quantile, plain logistic).
  5. **Ridge / lasso scaling:** dummies are not standardized; the logged counts and the `n_parties` × `n_defendants` product are **scaled to a standard deviation of 0.5** (Gelman's convention, matching an evenly split dummy). Scaled by hand, since `glmnet` standardizes all columns or none (Josh, option c).
  6. **Penalty:** `lambda.min`, tuned by an inner cross-validation within each outer fold (nested).
  7. Group lasso: an interaction may enter even if one of its main effects drops out. **Groups:** one per variable (all its dummies together) and one per interaction (Josh).
  8. **The 10/10 rule also applies to main-effect levels in the plain logistic model.** Small levels merge into one "other (small)" level per variable (Claude's default), which joins the reference level if it still fails. `DATA_DICTIONARY.md` section 5 updated; the bold full-training-data flag now covers levels as well as cells.
  9. Metrics as listed (OLS: R², RMSE, errors in days; quantile: pinball loss, pseudo-R¹, coverage, crossing; logistic: AUC, Brier skill, log loss, calibration). **Smearing correction** (Duan) applied when OLS predictions are turned into days (Josh).
  10. **Standard errors** for the reported full-training fits: clustered by court and consolidation group.
  11. **The holdout is used only after the models are picked.** Nothing touches it yet.
  12. Package check on FarmShare: OK to run.
  13. **Jobs split as small as possible**, to isolate problems.
- No code yet.

### 91. New: the 08 regression scripts (OLS, ridge, group lasso, quantile, logistic, ridge and lasso logistic)
- **Why (Josh, 1 Nov 2026):** the regression models, specified in `model_spec.xlsx` and changes 85–90, with jobs "as small as possible" and the longest time limit.
- **Files (all in `r/`):**
  - `reg_helpers.R`: shared code, which reads the specification, builds each design matrix, fits the models, and runs one job.
  - `model_spec.csv`: the choices from `model_spec.xlsx`, exported so R can read them without extra packages. **Regenerate it whenever the spreadsheet changes.**
  - One script per model, each taking `<run 1|2> <fold 1-5|full>`: `08-a_ols.R`, `08-b_ridge.R`, `08-c_group_lasso.R`, `08-d1_quantile_50.R`, `08-d2_quantile_90.R`, `08-e_logistic.R`, `08-f_logistic_ridge.R`, `08-g_logistic_lasso.R`.
  - `08-0_install_packages.R`: installs glmnet, grpreg and quantreg into the user library; run once on the login node.
  - `08-z_regression_summary.R`: scores each model and run once all 5 folds are in.
  - `submit_regressions.sh`: submits one Slurm job per model × run × fold (folds 1–5 plus "full"), 96 jobs for everything, each with a 2-day limit. Memory is set per model, more for run 2. It makes the log folder `~/reg_logs` first.
- **How it works:**
  - The training cases and folds come from `xgb_training_data()`, so folds are by consolidation group, as in 07-c/d/e.
  - **Inner folds** for tuning penalties come from a second hash of the same groups (seed 227). `xgb_training_data()` gains an optional `inner_seed` argument; nothing else in it changes.
  - A fold job fits on the other four folds and saves predictions for its own fold. A "full" job fits on all training cases and writes coefficients. Penalized full fits tune on the outer folds.
  - Columns absent from a fold's training part are left out of that fit (coefficient 0).
  - Unpenalized designs: intercept, each category against its most common level, logged counts, and interaction cells that don't involve a reference level.
  - Penalized designs: every level and cell its own column; logged counts and the count product scaled to SD 0.5.
  - Plain logistic: the 10/10 rule for levels and cells, counted on all training cases; small levels become "other (small)". It's fitted by IRLS on the sparse design.
  - OLS and plain logistic full fits give standard errors clustered by court.
  - Quantile regression uses quantreg's sparse Frisch–Newton solver. Aliased columns are dropped first, and the solver's work space is sized to the column count, because its defaults were too small. No standard errors.
- **Claude's choices to check:**
  - **grpreg standardizes (orthonormalizes) each group internally,** because its algorithm requires it. So "dummies not standardized" can't be applied to the group lasso; it applies to ridge and lasso (glmnet, `standardize = FALSE`).
  - **The smearing correction is also used for ridge and group lasso** predictions in days, not only OLS.
  - **The short-case lasso is the ordinary (not group) lasso,** per "logistic, ridge, lasso" in the sheet.
  - **Small plain-logistic levels go to "other (small)"** (change 90).
  - Penalties use glmnet's and grpreg's default lambda paths.
- **Metrics** (08-z, `models/reg/reg_summary.csv`, `reg_per_fold.csv`, `reg_calibration.csv`):
  - Duration models: R² and RMSE on the log scale; mean absolute error in days (smeared) and median absolute error in days (exp − 1).
  - Quantile models: pinball loss, pseudo-R¹ and coverage; crossing between 0.5 and 0.9.
  - Logistic models: AUC, Brier skill, log loss, and calibration by decile.
  - Each comes with a standard error across folds.
- **Tested** on about 4,900 synthetic cases (the fake project × 100), with planted effects:
  - The OLS recovered all of them: removed +1.01 (planted 1.0), top-20 firm +0.81 (0.8), log(1 + `n_parties`) 0.39 (0.4), and the planted interaction cell (480 Consumer Credit × over-50-case firm) −1.55 (−1.5).
  - The plain logistic converged in 6 iterations; the 10/10 rule merged the rare cause group and kept fewer interaction cells than OLS (16 vs 20; 12 vs 15).
  - All 8 models ran all folds and "full". 08-z scored them: OLS R² 0.492, ridge 0.486, group lasso 0.471; quantile coverage 0.501 and 0.897 (targets 0.50 and 0.90), crossing 0; AUC 0.854 (plain), 0.844 (ridge), 0.838 (lasso).
  - Run 2 ran: it added `n_counsel` and, for the plain logistic, `arrival_route` × `defendant_firm_appeared`.
  - 02-k still PASSes and 07-d runs with the edited `xgb_helpers.R`.
- **Not yet run on the real data.** Run times on 259,000 cases are unknown. Quantile and group lasso, especially in run 2 with `judge_group`'s about 1,450 levels, are the likeliest to be slow.

### 92. Docs brought in line with the 08 scripts (docs only; no code changed)
- **Why (Josh, 1 Nov 2026):** a review of the 08 scripts against the docs found places where the docs were stale or didn't match the code.
- **`EXPLAINER.md`:**
  - The `DATA_DICTIONARY.md` row says 37 covariates, not 35.
  - Section 7B: "no counsel listed" is 23% of training cases (it was "about a third" before the prisoner exclusion). A new paragraph says which leaky variables the regression runs hold out: run 2 adds the judge variables and `n_counsel` everywhere, but `consolidation_role` and `amicus` are in run 1 of the duration models (change 87), so for duration the run 1 vs run 2 comparison doesn't show what they add.
  - The plaintiff-representation decision now lists the current categories ("no firm listed" and the filled "no plaintiff listed" count as "1–10 cases", changes 72 and 82), and the `pro_se` paragraph says the defendant side was settled in change 70 (`defendant_pro_se`, `defendant_firm_appeared`).
  - Section 6: "no FJC record" removed from the examples of missing labels (those cases are excluded, change 42).
  - Section 5: the commands for the 08 jobs (install, submit, check, summarize).
- **`DATA_DICTIONARY.md` section 5:**
  - The count × count product uses **centred** logs (as the code and `model_spec.xlsx` do), and what that means for the main effects.
  - Clustered standard errors are for OLS and plain logistic only; the quantile fits have none.
  - Smearing is also applied to ridge and group lasso (change 91).
  - A level missing from a fold's training part: predicted like the reference level in the unpenalized models, at the intercept in ridge and lasso. (Change 90 item 3 said "like the reference level" for all models; left as written, since it's the record of the decision.)
- **`model_spec.xlsx`:** the label in row 7 reads "Counts logged (all models)", not "(squared-error models)" (change 88). The version before the edit is in the scratchpad.
- **Open, not changed:** change 90 item 10 recorded standard errors "clustered by court and consolidation group"; the code (change 91) clusters by court only. The dictionary now flags this. Josh to decide.

### 93. 08 regression scripts: fixes from the review (Josh's picks)
- **Why (Josh, 1 Nov 2026):** after the review behind change 92, Josh chose which code fixes to make. Not made: removing `--exclude=barley-03,barley-04` from `submit_regressions.sh` (left as is; its reason isn't recorded here).
- **`reg_helpers.R`:**
  - **Fold-specific setup (I):** reference levels, the SD-0.5 scaling and the centring of the count product come from each fold's training part. The 10/10 rule still counts on all training cases (change 89).
  - **Judge columns left out by a rule (H), run 2, unpenalized models:** judges are nested in courts, so some judge columns are redundant, and before this the QR step dropped them by column order. Now: in a court whose cases all have a named judge, the court's busiest judge is left out (that court's reference); across all levels, the most common level spanning courts (usually "other (fewer than 20 training cases)") is left out. Only redundant columns go, so the fit doesn't change. **A first version also dropped the busiest judge in courts that had cross-court cases. That restricted the model (one shared "other" effect against different references), and the test caught it (planted judge differences of 0.5 came out as low as 0.28). It was replaced before handover.**
  - **Step-halving (B)** in the plain logistic's IRLS, as in `glm()`; `halvings` is saved, and a fit that doesn't converge prints a WARNING.
  - **Penalty boundary (C):** each ridge, lasso and group lasso job saves `lambda_boundary` ("smallest", "largest" or "none").
  - **Inner folds in parallel (E):** `cv.glmnet(parallel = TRUE)` through doParallel; for the group lasso, the cross-validation is done in the helper the way `cv.grpreg` does it (path on all rows, each fold refitted on the same lambdas, pooled squared error), because `cv.grpreg` 3.6 can't run folds in parallel. Up to 5 processes (one per fold), forked so they share the data.
  - **Spec fingerprint (D):** each job saves the MD5 of `model_spec.csv`.
  - **Standard errors (G; Josh: keep court clustering, with warnings):** coefficients files gain `n_courts` (how many courts each column appears in) and `se_usable` (FALSE when it's one court, which includes every court dummy and judge). The header explains why.
- **`08-z_regression_summary.R`:**
  - **(A)** `folds_converged` for the plain logistic, `folds_lambda_at_boundary` for the penalized models, as rows of `reg_summary.csv` and FLAG lines.
  - **(D)** a model and run whose 5 folds don't share one `model_spec.csv` MD5 (or were made before this change) is listed as not scored.
  - **(J)** R² and Brier skill use the fold's training mean as the baseline (pseudo-R¹ already used the training quantile). `mean_abs_error_days` now uses exp(prediction) − 1, like the median error.
  - **Claude's addition, to check:** a new `rmse_days` with the smeared mean prediction, so the smearing factor (Josh, change 90) still has a metric it suits.
- **`08-0_install_packages.R`:** also installs doParallel (and with it foreach). **Rerun it once on the login node.**
- **`submit_regressions.sh`:** comment on what the 8 CPUs are used for. Memory unchanged.
- **Docs:** `DATA_DICTIONARY.md` section 5 (fold-specific setup, judge rule, the SE warning, scoring; the change 92 open item is settled); `EXPLAINER.md` rows for 08-0 and 08-z.
- **Tested** on about 4,800 synthetic cases (the fake project × 100), with judges nested in 6 courts, "other (fewer than 20 training cases)" only in 2 of them, and planted judge effects (J1 +0.5, J2 −0.5):
  - All 8 models ran all folds and "full" in both runs; 08-z scored them.
  - **Same fit:** the judge rule against plain treatment coding (the code before this change), OLS and logistic: equal rank, fitted values equal to within 1e-12. The rule left out the busiest judge in 4 courts plus the "other" level.
  - **Judge effects recovered:** J1 +0.43 to +0.54 and J2 −0.42 to −0.57 against each court's reference; `se_usable` FALSE for all court and judge rows (17 of 88 OLS columns).
  - **Group lasso CV:** lambda.min equal to `cv.grpreg`'s on the same folds (0.024230). Parallel `cv.glmnet` equal to serial.
  - **Step-halving:** with steps deliberately made 3 times too long, the fit still converged to glm's answer (11 halvings); on normal data, 0 halvings and glm's coefficients.
  - **08-z:** a fold with a changed MD5 left OLS run 1 unscored with the reason; a fold marked not converged gave "FLAG logistic run 2: 4 of 5 folds converged".
  - **Ridge and ridge logistic hit the smallest lambda in every fold** on the synthetic data (strong signal, many cases per column). The flag works; whether it happens on the real data is to be seen.
- **Not yet run on the real data.**

### 94. Regression decisions after the review (no code changed)
- **Josh (1 Nov 2026):**
  - **Ridge at the smallest penalty:** if `lambda.min` is at the end of glmnet's path on the real data, note the result and move on (08-z's FLAG line records it). The path isn't extended.
  - **Memory for the parallel inner folds:** decide after the pilot.
  - **Pilot first:** fold 1 of each model, runs 1 and 2, to measure time and memory before submitting the rest.
  - **`rmse_days` kept** (change 93's addition).
  - **`amicus` and `consolidation_role` stay in run 1 of the duration models**, on purpose (change 92's note).
  - **Holdout choice:** the model with the best cross-validated score within each family goes to the holdout.
- **`submit_regressions.sh`:** the usage comment for a subset now starts with `env`, since `RUNS=... bash ...` doesn't work in tcsh, FarmShare's login shell.
- **Standard errors for the court (and judge) dummies:** settled in change 95 (option a).

### 95. Standard errors: option (a), a second set clustered by consolidation group
- **Why (Josh, 1 Nov 2026):** with court in the model, court clustering gives the court and judge dummies no usable standard error (change 93's `se_usable = FALSE`), because each court's residuals add up to zero. Josh chose option (a): keep court clustering for everything else, and use standard errors clustered by consolidation group for those coefficients.
- **`xgb_helpers.R`:** when `inner_seed` is given (the 08 scripts only), `xgb_training_data()` also returns `cons_group`, an anonymous code for each case's consolidation group (the MD5 of its key, as defined in `03_holdout.R`). The folds and everything else are unchanged; 07-c/d/e don't pass `inner_seed`.
- **`reg_helpers.R`**, full fits of OLS and the plain logistic: the coefficients files gain:
  - `se_cluster_group`: clustered by consolidation group. Most groups are one case, so it's close to ordinary robust standard errors.
  - `se_reported`: the court-clustered value where `se_usable` is TRUE, and the group-clustered one otherwise (the court dummies, the judges, cells found in one court).
  - `se_type`: "court" or "consolidation group".
  - The quantile and penalized files get an empty `se_cluster_group`.
- **`DATA_DICTIONARY.md` section 5:** describes the second set.
- **Tested** on the synthetic data (6 courts): the court dummies' court-clustered SEs were about 0.003, misleadingly small, while their group-clustered SEs were about 0.035. `se_reported` took the group value for the 5 court dummies and the court value for the rest (70 of 75 rows in the logistic). The quantile run still writes its file.

### 96. Group lasso: more memory and fewer inner folds at once
- **Why (Josh, 1 Nov 2026):** in the pilot, `group_lasso` run 1 fold 1 ran out of its 48 GB after 20 minutes (peak about 50 GB). grpreg needs a dense copy of the design, and change 93 runs the 5 inner-fold fits in parallel, each forked process with its own working copies. Josh: do both, more memory and fewer at once.
- **`reg_helpers.R`:** the group lasso runs **2 inner folds at a time** instead of 5 (`gl_workers`, from the environment variable `REG_GL_WORKERS`, default 2). The fit doesn't change, only how many folds run at once. Ridge and the logistic penalized models are unchanged (glmnet, 5 at a time).
- **`submit_regressions.sh`:** group lasso memory **128 GB for run 1** (was 48) and **176 GB for run 2** (was 96; it fits FarmShare's 191 GB nodes).
- **Tested** on the synthetic data: group lasso folds ran with 2 workers and with 1.
- At the time of this change the pilot's run 2 group lasso (96 GB, 5 at once, the old settings) was still running.
- **Error message fixed:** when the out-of-memory killer stops one forked worker, `mclapply` returns nothing for that fold, and the old check then failed with a second, unclear error ("values must be length 1"), which is what the run 1 log showed. Now it says which inner fold failed and that the process was probably killed for memory. Tested by faking a worker that returns nothing.
- **Pilot timings (fold 1, real data):** every model except the group lasso finished in **0.3–1.3 minutes**, run 1 and run 2.
  - Columns, run 1 / run 2: OLS 973 / 2,426; ridge 1,158 / 2,617; quantile 482 / 1,935; plain logistic 755 / 1,560; ridge and lasso logistic 1,916 / 3,436.
  - In the plain logistic, the 10/10 rule merged 48 cause groups, 9 diversity pairs, 8 natures of suit and 3 courts, plus 672 judges in run 2. It kept 188 of the 411 nature of suit × plaintiff firm cells, and 44 of the 584 cause group × arrival route cells.

### 97. XGBoost on the regressions' variables, and one comparison of all the models
- **Why (Josh, 2 Nov 2026):** to compare XGBoost, OLS and the quantile median fairly. The models already share their cases and folds; this matches the variables, saves XGBoost's per-case predictions and scores every model on every metric in one place.
- **`07-c_xgboost.R`:**
  - **Two new sets, `reg_run1` and `reg_run2`:** exactly the variables of the 08 models' run 1 and run 2 (the non-interaction rows of `model_spec.csv`; the duration list for log duration, the short-case list for ended within 60 days). No logs or interaction terms, which trees don't need.
  - **For log duration, `reg_run1` is the same 27 variables as the `main` set,** so the old main-set XGBoost was already matched to run 1 there. `reg_run2` is `sensitivity` without `defendant_firm_rank` and `pro_se` (31 vs 33). For ended within 60 days, `reg_run1` also leaves out the 4 "Sensitivity only" variables (23).
  - **Each case's cross-validated prediction is saved** in `models/xgb_cv/xgb_<outcome>_<set>_cv.rds`, with its fold, outcome, each fold's smearing factor (log duration) and the `model_spec.csv` MD5.
  - **Outcomes and sets from the command line** (`Rscript 07-c_xgboost.R log_duration,short_60 reg_run1,reg_run2`); with arguments, the summary and plot names get a suffix so they don't overwrite the full run's files. With no arguments it runs as before.
- **`xgb_helpers.R`:** `cv_predict()` can also return each fold's smearing factor (mean of exp(residual) on its training part). Off by default, so 07-d is unchanged.
- **New `08-y_compare_models.R`:** for each run, OLS, ridge, group lasso, quantile median and XGBoost (log duration), and plain, ridge and lasso logistic and XGBoost (ended within 60 days):
  - every model on every metric: R², RMSE and mean absolute error (log), mean and median absolute error in days, RMSE in days (not for the quantile median); AUC, Brier skill, log loss;
  - baselines from each fold's training part, as 08-z (07-c's own summary uses the mean of all cases; the R² differs in the 4th decimal);
  - paired differences for every pair, with SE = sd(5 per-fold differences) / sqrt(5) and the number of folds each model was ahead;
  - stops if the models don't share cases, folds and outcomes, or came from different `model_spec.csv` versions.
- **Tested** on the synthetic data (7 regression models x 2 runs x 5 folds, then 07-c with the new sets): 08-y's scores for the regressions matched 08-z's exactly (48 values); XGBoost's RMSE and AUC matched 07-c's summary and its R² differed in the 4th decimal (the baseline); the variable counts matched `model_spec.csv` (27 / 31 duration, 23 / 31 short-case).

### 98. Random forests on the regressions' variables and the shared folds
- **Why (Josh, 2 Nov 2026):** to put the forests into the same comparison. Josh asked whether out-of-bag error is good enough to choose models for the test set. It's fine for choosing among forests, but it doesn't keep consolidation groups together (a case's related cases can be in the trees that predict it), and it can't be paired fold by fold with the other models.
- **New `07-f_forest_cv.R`:** the forests of 07-a (log duration, 500 trees, leaf 5) and 07-b (ended within 60 days, probability forest, 500 trees, leaf 10) on the `reg_run1` / `reg_run2` variables (as 07-c, change 97):
  - each fitted 5 times, on 4 folds, predicting the 5th, with the same cases and folds as 07-c and the 08 models;
  - smearing factor for days from each fold's training part, using the forest's out-of-bag predictions (its in-sample residuals are far too small);
  - one more forest on all the cases gives the out-of-bag score on the same cases; `forest_cv_summary_*.csv` shows cross-validated vs out-of-bag and the gap;
  - each case's predictions saved in `models/forest_cv/`; no permutation importance, forests not saved.
- **`08-y_compare_models.R`:** includes the forest for both outcomes when its file is there.
- **07-a and 07-b are unchanged.**
- **Tested** on the synthetic data, with the 08 models and 07-c run in the same session: the forest went into 08-y's tables and pairs for both outcomes and runs.

### 99. Run 3 (run 2 without n_counsel), and SHAP values for XGBoost
- **Why (Josh, 2 Nov 2026):** "I can't in good conscience keep n_counsel. There's too much evidence of leak." In run 2, `n_counsel` took 30% of XGBoost's gain for log duration and 24% for ended within 60 days, about twice the next variable. Josh asked for a run 3 (the sensitivity variables without `n_counsel`) for the tree models, OLS and plain logistic, to keep the SHAP files this time, and to be able to comment on circuit, court and judge.
- **`xgb_helpers.R`:** new `spec_keep()`, the one place that says which `model_spec.csv` rows each run uses. Runs 1 and 2 are unchanged. Run 3 is run 2 without `n_counsel` and without any interaction that uses it (there are none now). `model_spec.csv` and `model_spec.xlsx` are not changed, so the MD5 check still passes for runs 1 and 2.
- **`reg_helpers.R`:** `spec_terms()` uses `spec_keep()`; jobs accept run 3. The 08-a to 08-g usage lines say `<run 1|2|3>`.
- **`submit_regressions.sh`:** run 3 gets run 2's memory (`env RUNS="3" bash ... ols logistic`).
- **`07-c_xgboost.R`:**
  - set `reg_run3`; the reg_run sets use `spec_keep()` (so `xgb_helpers.R` is now sourced before them);
  - circuit is read too, only to group the SHAP values (it isn't a model variable: courts nest in circuits);
  - **SHAP** (`n_shap`, default 20,000 sampled cases; 0 turns it off) from the all-cases model 07-c already fits for gain. Each prediction is split exactly into a part for each variable (one-hot columns added back up); the parts add up to the prediction, which the script checks. Saved per case in `models/xgb_shap/xgb_<outcome>_<set>_shap.rds` (row, outcome, prediction, baseline, SHAP by variable, the variables' values and circuit), and the model itself as `xgb_<outcome>_<set>_full.json`;
  - `xgb_<outcome>_<set>_shap_summary.csv`: mean |SHAP| by variable and its share, and for categories `share_within_levels`, the part of a variable's SHAP spread within its own levels (the same court contributing differently in different cases, which happens only through interactions with other variables);
  - `_shap_location.csv` (when court is in the set): court's SHAP, judge_group's, and the two added, each as shares of its sum of squares between circuits, between courts in a circuit, between judges in a court (judges keyed within their court), and within;
  - `_shap_by_court.csv`: mean SHAP of court, judge_group and the two added, by circuit and court. Judge-level values stay in the `.rds`, not in a csv;
  - this runs for every set 07-c fits, not just `reg_run3`.
- **`07-f_forest_cv.R`:** set `reg_run3`; permutation importance from the all-cases forest it already fits (`rf_<outcome>_<set>_importance.csv`). It's out-of-bag, so not group-safe, but fine for ranking. No forest SHAP (ranger has none; it would need the `treeshap` package).
- **Docs:** EXPLAINER.md (07-c, 07-f, 08 scripts, 08-y, 08-z, `submit_regressions.sh`, output files, the run 3 note and command) and DATA_DICTIONARY.md (run 3 in the model key and on the `n_counsel` row).
- **`08-y_compare_models.R`, `08-z_regression_summary.R`:** include run 3. In 08-y, models not fitted on run 3 (ridge, lasso, group lasso) are listed as not included. Josh then added both quantile models to run 3 for completeness (no code change; the 90th percentile is scored in 08-z, not 08-y).
- **Submitted on FarmShare (2 Nov 2026):** 24 regression jobs for run 3 (OLS, quantile median and 90th, plain logistic; folds 1–5 and full; jobs 1926298–1926321), XGBoost (1926324) and the forests (1926325).
- **Tested** on the synthetic data, with circuits and judges planted (circuit 9's two courts +0.5; one judge in one court +0.7 on log duration):
  - run 3 = run 2 minus `n_counsel` for both families, same interactions;
  - OLS and plain logistic, runs 2 and 3, folds 1–5 and full; 07-c on `reg_run2,reg_run3`; 07-f on `reg_run3`; 08-y and 08-z both included run 3;
  - SHAP added up to the predictions (largest gap 6e-06); the SHAP rows matched the cross-validation file's; the saved model reloaded;
  - the location split found the planted effects: 96% of court's SHAP between circuits, and 74% of judge_group's between judges within a court.

### 100. Run 4: run 3 with the post-filing judge labels pooled
- **Why (Josh, 2 Nov 2026):** run 3's SHAP values showed that a few `judge_group` / `judge_type` labels carry what happened after filing. "unassigned" and "(no judge listed)" (no judge by collection: the case likely ended before assignment) and "appointed after filing" (the collection-time judge joined the bench after filing: the case was reassigned) are about 2.4% of cases but 21–36% of judge_group's within-court variation, with effects of up to 2.5 log units. Magistrate judges, by contrast, contribute less than their share of cases. Options offered: recover the judge at filing from the docket text; pool the leaking labels (option 2); drop those cases (advised against: it selects on what happens later). Josh: "at this point, I don't want to rebuild the data from scratch. create the run 4 (option 2)".
- **`xgb_helpers.R`:** run 4 = run 3's variables (`spec_keep()`), and new `recode_run4()`:
  - `judge_group`: "unassigned", "(no judge listed)" and every case whose `judge_type` is "appointed after filing" join the existing cross-court level "other (fewer than 20 training cases)";
  - `judge_type`: unassigned, no judge listed, appointed after filing and not matched become "unknown";
  - named judges keep their own levels, so the differences between judges stay; the variable names don't change, so the judge reference-level rule (change 93), the 10/10 rule and the SHAP location tables work as before;
  - applied to the model data only, after the cases and folds are drawn (`train_fjc` unchanged); the log prints how many cases were pooled;
  - not fixed: reassignments between judges already on the bench (invisible in these data), and `any_referral`.
- **`reg_helpers.R`:** run 4 applies `recode_run4()` after reading the data; jobs accept runs 1–4 (08-a to 08-g usage lines say `<run 1-4>`).
- **`07-c_xgboost.R`, `07-f_forest_cv.R`:** set `reg_run4` (the recode applied to that set only; SHAP and importance as for run 3).
- **`08-y_compare_models.R`, `08-z_regression_summary.R`:** runs 1–4. **`submit_regressions.sh`:** run 4 gets run 2's memory.
- **Docs:** EXPLAINER.md (scripts, run 4 note and command) and DATA_DICTIONARY.md (model key, `judge_group` and `judge_type` rows).
- **Tested** on the synthetic data with the leak planted (2% "unassigned" cases 2 log units shorter, 3% "appointed after filing" 1.2 longer): OLS, both quantiles and plain logistic on runs 3 and 4 (folds 1–5, plus full for OLS and logistic), 07-c on `reg_run3,reg_run4`, 07-f on `reg_run4`, 08-z and 08-y. The log reported the pooled cases; run 4's SHAP file and OLS coefficients have no unassigned or appointed-after-filing level; R² fell from 0.57 to 0.47 (OLS), as it should once the planted leak is gone.

### 101. The baseline as a row of the comparison table
- **Why (Josh, 2 Nov 2026):** Project Part 1, 6(c), asks for a simple baseline reported with the same evaluation procedure. Josh: "just add the mean to the comparison table".
- **`08-y_compare_models.R`:** a "baseline" model in every outcome and run: each case is predicted by its fold's training mean of log(1 + days) (for `rmse_days`, times that fold's smearing factor), or its fold's training share of short cases. It's scored on every metric and paired with every model, like the others. No new data or FarmShare jobs: it's built from the cases and folds already loaded.
- **Tested** on the synthetic results from change 100: baseline R² and Brier skill 0 (they're measured against it); AUC 0.5 within each fold (0.49 pooled over all cases, since the five folds' training shares differ slightly and the pooled ranking picks that up); and baseline rows in `compare_scores.csv` and `compare_pairs.csv`.

### 102. Sample sizes in the explainer
- **Why (Josh, 3 Nov 2026):** for the report's holdout section (Project Part 1, section 4). Josh read the current holdout count, 66,583, from `00_sample.R`'s "Holdout split loaded" line on FarmShare (a count only).
- **`EXPLAINER.md`:** a sample-size table after the sample definition: at the split (24 Oct 2026) 398,403 total, 318,709 training, 79,694 holdout (20.0%); now 333,027 total, 266,444 training, 66,583 holdout (20.0%); and the cases the log-duration (258,847) and 60-day (264,161) models use.

### 103. New script: `r/06-a_judge_duration_plot.R`
- **Why (Josh, 5 Nov 2026):** a plot of the relationship between judge and duration for the judges with the most cases.
- **What it does:** training cases that ended in court; the 25 judges (`n_judges`) with the most of them, leaving out judge_group's pooled levels ("other", "unassigned", "(no judge listed)"). One box and whiskers per judge, ordered by median, coloured by court:
  - left: days to ending on a log scale, with the median of all cases;
  - right: each case's log(1 + days) minus its court's median (all of that court's training cases), shown as a ratio, so a judge is compared with the rest of the same court;
  - no outlier dots (thousands per judge); not adjusted for case mix (the 07-c SHAP judge effects are).
- **Labels:** "court J1 (n)" by default, with the judge's usual type marked (M) magistrate or (S) senior, so the plot carries no names; `show_names <- TRUE` labels by name (judge_group). The csv has each judge's court, usual type, cases, quartiles and median in days, the court median and the ratio to it (and the name only with `show_names`).
- **Tested** on the synthetic data with judges and a court effect planted (one judge +0.7 log units): the planted judge was at the top of both panels (ratio to its court 1.47); both label modes ran; titles and axes checked in the PNG.

### 104. New script: `r/06-b_circuit_duration.R`
- **Why (Josh, 5 Nov 2026):** the mean duration of cases in each circuit.
- **What it does:** training cases that ended in court, by circuit: cases, mean, median and geometric mean days (exp(mean log(1 + days)) − 1, the models' scale), standard deviation, and the share ending within 60 days (transfers out before day 60 left out, as the short-case models). D.C. is shown as "D.C. (0)". Prints the table and the all-circuit mean and median; writes `plots/circuit_duration.csv`. Not adjusted for case mix or court.
- **Tested** on the synthetic data with a circuit effect planted (circuit 9 +0.5 log units): the means matched a direct query and circuit 9 had the longest durations.

### 105. Data dictionary reorganized by model and run
- **Why (Josh, 5 Nov 2026):** "simplify the data dictionary to have section 1 A (all covariates, including interactions used for the log(duration) run 1); B (added for run 4); C (the short-case run 1); D (added for run 4); E (covariates considered but not used); Section 2 Values and rare categories; Section 3 Notes".
- **`DATA_DICTIONARY.md`:**
  - **1A** log duration run 1: 27 covariates with full definitions, and its 3 interactions; **1B** added in run 4: `judge_group`, `judge_type` (with the run 4 pooling) and `any_referral`; **1C** short case run 1: the 23 covariates (definitions in 1A) and its 6 interactions; **1D** added in run 4: the four duration-only covariates, the three judge variables and `arrival_route` × `defendant_firm_appeared`; **1E** not used: `n_counsel` (run 2 only), `circuit`, `city`, `cause_title`, `pro_se`, `defendant_firm_rank`, `is_consolidated`, each with the reason.
  - **2:** the value counts (few and many categories) and the rare-category table with the change 82 decision, merged.
  - **3:** sources, the four runs, near-duplicate pairs, things the counts turned up, recodes, interaction and 10/10 rules, model settings, outcomes and scoring, shortened.
  - The lists were checked against `spec_keep()` on `model_spec.csv` (run 1 and run 4, each family). Section 3 shortens some details (for example the court-clustering rank warning, the before/after counts of the habeas exclusion and the change 76 drops, and the per-firm notes); the full previous version is kept locally as `DATA_DICTIONARY_2026-11-05.md` (git-ignored, like `DATA_DICTIONARY_2026-10-30.md`).
- **Comments pointing to old section numbers** updated in `reg_helpers.R`, the 08-a to 08-g scripts and `02-c_data_checks_oddities.R`.

### 106. New script: `r/07-g_decision_tree.R`, and the tree in 08-y
- **Why (Josh, 6 Nov 2026):** "give me script for a decision tree on run 1 and run 4 variables, for both the log(duration) and the binary". Josh ran these trees to have an illustration: a single tree whose splits can be read, next to the forest and XGBoost. They are not a candidate for the final model.
- **rpart on FarmShare:** the first job (1943072) stopped after 18 seconds with "The rpart package isn't available": FarmShare's R module doesn't include it. Josh installed it from CRAN into his own R library on the login node, with his approval, and resubmitted. Add it to the package versions in the code zip.
- **What it does:** a single CART tree (rpart, which comes with R; nothing to install) for log(1 + days) (cases that ended in court) and for ended within 60 days, on the `reg_run1` and `reg_run4` variables (as 07-c / 07-f: no logs or interaction terms; run 4 with `recode_run4()`). The 60-day tree is a regression tree on 0/1, so each leaf predicts the share of short cases and pruning minimizes the Brier score (rpart's "class" method would prune on misclassification).
- **Tuning, inside each outer fold:** grow to cp = 0.0001 with leaves of at least 20 cases, cross-validate with rpart on the inner folds (seed 227, consolidation groups together, as the 08 penalty tuning), prune at the smallest inner error (as lambda.min), predict the outer fold. The summary flags a fold whose chosen cp is the smallest tried. Smearing factor for days as the 08 OLS (each fold's mean exp(residual) on its training part).
- **Outputs:** `models/tree_cv/tree_<outcome>_<set>_cv.rds` (same layout as 07-f's, so 08-y reads it) and `_full.rds` (the all-cases tree, tuned on the outer folds; holds judge-level values); `models/tree_cv_summary_*.csv` (cp and leaves per fold, scores); `models/tree_<outcome>_<set>_importance.csv` (rpart importance, primary splits only: competitor and surrogate splits are off for speed, and no NAs need routing); `plots/tree_<outcome>_<set>_top.png` (first 3 levels; factor splits with more than 3 levels going left, and every judge_group split, shown as "k of n levels", so no names).
- **`08-y_compare_models.R`:** the tree is included only when asked for, with `Rscript 08-y_compare_models.R tree`, which writes `models/reg/compare_scores_with_tree.csv` and `compare_pairs_with_tree.csv` (Josh, 6 Nov 2026: "instead of overwriting compare scores, create a new csv"). Without `tree`, 08-y leaves the tree out and writes `compare_scores.csv` and `compare_pairs.csv` exactly as before. Runs without a tree (2 and 3) list it as not included. Tested: the default files were byte-identical before and after a `tree` run, and the other models' rows in the `_with_tree` files matched them.
- **Tested** on the synthetic data (about 4,700 cases, effects planted for arrival route, big-firm defendant, parties, court, one judge, and an interaction): the planted variables ranked at the top of the importance, judge_group entered in run 4, no fold was at the smallest cp, the tree's scores fell between the baseline and OLS (the planted effects are additive, which favours OLS), and 08-y ran with the tree rows and paired differences. A fake set of the real size (260,000 cases, a 3,000-level factor) took about 10 seconds per tuned tree and under 300 MB.

### 107. New script: `r/08-x_error_by_duration.R`
- **Why (Josh, 6 Nov 2026):** "Is the RMSE also higher because of short cases or just the long cases?" ... "do write that short script, for my curiosity".
- **What it does:** reads the saved cross-validated log-duration predictions (07-c XGBoost; the 07-f forest and 07-g tree if present) for runs 1 and 4, adds the baseline (each fold's training mean, with its smearing factor, as 08-y), and splits each model's squared error by the case's actual duration: 0–29, 30–179, 180–364, 365–729 and 730+ days. Per band: cases and share of cases; RMSE and share of the squared error on log(1 + days) and in days (exp(pred) x the fold's smearing factor - 1); mean actual, mean predicted, and mean predicted minus actual days. Writes `models/reg/error_by_duration.csv`. Training predictions only; no data read.
- **Tested** on the synthetic data (baseline and tree): the shares of the squared error add to 1, and the bands recombine to 08-y's overall rmse_log and rmse_days for each model and run.

### 108. Project Part 2: the run 4 XGBoost models applied to the holdout, `r/09-a_holdout_xgboost.R`
- **Why (Josh, 8 Nov 2026):** "Starting part 2, with the test. draft code to use the pipeline to process and apply the XGBoost model from the training to the test set ... with the run 4 covariate set". This is the first script that reads the holdout.
- **Pipeline:** the holdout cases go through the training pipeline unchanged:
  - `00_sample.R`'s coding, whose judge_group (fewer than 20 training cases), cause_group (fewer than 100) and cause-fill rules are already computed from training cases only;
  - `xgb_training_data()` with a new `from` argument (`xgb_helpers.R`; default `train_fjc`, so 07-c, 07-d, 07-f and 07-g are unchanged), `outcome_data()` and `recode_run4()`;
  - one-hot columns for the TRAINING categories in the model's column order; a holdout category the training cases never had gets zeros in that variable's columns, and the counts are printed;
  - the model 07-c saved (`xgb_shap/xgb_<outcome>_reg_run4_full.json`, all training cases, median trees from the folds), not refitted.
- **Checks:** the training cases are rebuilt through the same steps; the columns must equal the model's and 07-c's own `design()` matrix, and the reloaded model must reproduce 07-c's saved predictions for the SHAP sample. It stops if model_spec.csv changed since training, if a case is in both sets, or if no holdout cases are found.
- **Scores:** as 08-y; R-squared and Brier skill against the TRAINING mean or share (fixed before the holdout is seen); days with the mean of the 5 cross-validation smearing factors. Next to each: the cross-validated score from 07-c's saved predictions and the training-mean baseline on the holdout. 95% intervals from 1,000 bootstrap resamples of consolidation groups.
- **Guard and log:** stops unless run with the word `use_holdout`; each run adds a line (time, outcome, model MD5, cases) to `models/holdout/holdout_use_log.csv`.
- **Tested** on the synthetic data split 80/20, with a court and a judge planted only in the holdout: the guard stopped a run without `use_holdout`; the reloaded models reproduced 07-c's predictions exactly (gap 0); the unseen court and judge were counted (22 and 31 cases); holdout scores were close to the cross-validated ones (log duration R-squared 0.413 vs 0.429; short_60 AUC 0.849 vs 0.844); the prediction file held only holdout cases, and the log recorded both outcomes. The first test run found that an empty holdout gave blank scores instead of an error; the script now stops.

### 109. New script: `r/10-a_ols_full_run4.R` (OLS on all training cases, run 4, in one file)
- **Why (Josh, 22 Nov 2026):** shifting to inference: "write an annotated r script that puts all of the steps for an ols fit on the full training set in one file, without all of the aspects of the code that allowed for tweaks/choices/variation".
- **What it does:** the same fit as `08-a_ols.R 4 full`, in ten annotated steps with the choices fixed: sources `00_sample.R` (the cases and covariates); lists the 30 run 4 variables and 3 interactions by name (DATA_DICTIONARY.md 1A and 1B) instead of reading `model_spec.csv`; reads the training cases with their consolidation group; missing category -> "(NA)", missing count -> 0; cases that ended in court; the run 4 judge recode; logged counts; most-common reference levels; the judge reference rule; interactions; pivoted-QR OLS; SEs clustered by court and by consolidation group, `se_reported` as before. New columns: `t_value` and `p_value` (t with courts - 1 degrees of freedom for court-clustered SEs, normal for group-clustered). Doesn't source `xgb_helpers.R`, so it doesn't need xgboost.
- **Standard errors from the `sandwich` package** (Josh: "let's use sandwich as Ramesh advised"; Part 2 requires it): the model is refitted with `lm()` on the non-aliased columns and the reported SEs are `sandwich::vcovCL(type = "HC1")`, clustered by court and by consolidation group. The hand-written sandwich formula stays as a check: the script stops if the coefficients differ by more than 1e-6 or the SEs by a relative 1e-6. `lm()` needs the design as a dense matrix (about 5 GB on the real data), so the job asks for 64 GB. Writes `ols_run4_full_standalone_coefficients.csv`; 08-a's file is left alone.
- **Tested** on the synthetic data against `run_reg_job("ols", c(4, "full"))`: the same 94 terms in the same order, and coefficient, both SEs, n_courts, se_usable, se_reported, se_type and aliased identical (largest difference 0); the planted arrival-route effect (+1.0) came out at 0.978. With sandwich: vcovCL matched the hand-written SEs to a relative 2.4e-10 (court) and 1.3e-12 (group), and the whole table still matched 08-a's (SE differences below 4e-12). The synthetic courts all have "other" cases, so the busiest-judge-per-court branch wasn't triggered there; its code is copied unchanged from `reg_helpers.R`.

### 110. New script: `r/10-b_reference_levels.R` (what the OLS intercept and judge coefficients are measured against)
- **Why** (Josh, 23 Nov 2026): no file listed the reference (left-out) levels, so the coefficients table couldn't be read on its own; he asked for the references and, for judge_group, both the number of "other" cases per court and the courts that use a reference judge.
- **What it does:** runs 10-a's steps 1-6 unchanged (it reads 10-a's own code up to the design matrix, so the references are exactly the fit's), fits nothing, and writes to `models/reg/`:
  - `ols_run4_reference_levels.csv`: per variable, the reference level, cases at it and share, number of levels (counts: 0, since the intercept has log(1 + count) = 0; the two category interactions: any cell with a reference level; the count product: centred, so 0 at the mean logs).
  - `ols_run4_judge_reference_by_court.csv`: per court, its cases, cases in "other (fewer than 20 training cases)" and their share, cases in any other cross-court level, named judges, judge coefficients, and what those are measured against (the court's "other" cases, or its busiest judge). No judge names.
  - `ols_run4_reference_judges.rds`: the reference judges (court, judge, cases). Judge names stay in .rds files.
  - Prints the table, the cross-court judge levels, and how many courts have fewer than 20 / 50 / 100 "other" cases; and checks against 10-a's coefficients file if it is there (no reference level has a coefficient, every other level has one).
- **Tested** on the synthetic data with one court (vid) planted with no unassigned or post-filing cases: vid came out as the one reference-judge court, its busiest judge (266 cases) chosen, the other five courts' "other" counts matched the planted data (34-46), the most common court / nature of suit / jurisdiction matched, and the check against 10-a's coefficients passed. This also exercised 10-a's busiest-judge branch, which change 109's test hadn't reached.

### 111. New script: `r/10-c_ols_holdout_run4.R` (Part 2, 3(b): the same OLS fitted on the holdout)
- **Why** (Josh, 26 Nov 2026): 3(b) asks for the part (a) model fitted on the held-out data, comparing estimates, CIs and significance. The handout: "Keep that specification fixed when fitting it to each sample."
- **How the specification is kept fixed:** runs 10-a's steps 1-7 on the training cases (every choice is 10-a's own), then 10-a's steps 3-5 again with `FROM holdout_fjc` (same SQL, missing-value coding, run 4 recode), and builds 10-a's exact columns for the holdout from the training levels, references, judge columns, interaction cells, and the count product centred at the training means. Self-check: the builder applied to the training cases reproduces 10-a's design exactly, or it stops. Holdout cases at a level with no training column are dropped and counted; training columns with no holdout cases are not estimable there.
- Holdout SEs as 10-a: `sandwich::vcovCL` HC1, by court where the column is in >= 2 holdout courts, else by consolidation group; t (courts - 1) or normal. Training numbers are read from 10-a's file, not refitted.
- Guarded by the word `use_holdout`; adds a line to `models/holdout/holdout_use_log.csv` (the holdout's second use, required by 3(b)).
- Writes `models/reg/ols_run4_holdout_coefficients.csv` and `ols_run4_train_vs_holdout.csv` (per term: both fits' coefficient, SE, 95% CI, p, cases; sign agreement; significant in both / training only / holdout only / neither at p < 0.05 uncorrected; training estimate inside the holdout CI; fewer than 20 holdout cases).
- **Tested** on the synthetic data (3,711 training, 919 holdout cases, an unseen court planted in the holdout): the self-check passed; 88 holdout cases at unseen levels dropped (court 28, judge 61); planted effects recovered in both samples (removed +1.0: training 0.998, holdout 0.946; big firm +0.8: 0.777 / 0.804); the guard stopped without `use_holdout`; the log line was written.

### 112. New script: `r/10-d_ols_bootstrap_run4.R` (Part 2, 3(c): bootstrap CIs on the training cases)
- **Why** (Josh, 26 Nov 2026): bootstrap CIs for every coefficient, two schemes: consolidation groups, and consolidation groups resampled within each court. 1,000 resamples each.
- **How:** 10-a's design is built once; each resample refits with case weights (times its group was drawn), b = (X'WX)^-1 X'Wy, by 10-a's pivoted QR. Seeds by resample number. Self-check: weights of 1 reproduce 10-a's coefficients.
- **Missing, not 0:** a coefficient is missing in a resample if its column is aliased there, or if it is part of a new exact dependence there (e.g. a court's "other" cases not drawn), since what it compares has changed. Intervals (percentile, with the bootstrap SE) only for coefficients estimable in >= 95% of resamples; otherwise blank, with the count. (Josh asked why not use the resamples where a coefficient is present: those are a selected subset, a one-case level gives a near-zero-width interval, and a changed dependence changes what the coefficient means.)
- **Running:** a Slurm array of 40 tasks x 50 resamples (1-20 groups, 21-40 groups within court), then `combine`, which writes `models/reg/ols_run4_bootstrap_ci.csv` (per term and scheme: resamples estimable, bootstrap SE, percentile CI, next to 10-a's sandwich SE and CI, with SE and width ratios).
- **Tested** on the synthetic data (60 resamples per scheme in 4 tasks): self-check passed; planted effects inside both schemes' intervals; 1 resample per scheme had a new dependence and those coefficients were recorded as missing; combine read all tasks and rejected nothing.

### 113. New script: `r/10-e_multiple_testing_run4.R` (Part 2, 3(d): Bonferroni and Benjamini-Hochberg)
- **Why** (Josh, 26 Nov 2026): corrections of 10-a's coefficient p-values at 0.05, for two families: all coefficients (2,345 on the real data) and all except the judge dummies (962). Intercept and aliased terms not tested.
- Reads 10-a's file only (no data, seconds; runs on a Mac). Writes `ols_run4_multiple_testing.csv` (per term: raw p, adjusted p and significance per family) and `ols_run4_multiple_testing_summary.csv` (per family and variable: tests, significant raw / Bonferroni / B-H).
- **Tested** on the synthetic file: 91 and 74 tests; counts checked against `p.adjust`.

### 114. New script: `r/10-f_wald_tests_run4.R` (joint Wald tests with the full sandwich covariance)
- **Why** (Josh, 26 Nov 2026): joint tests, with `vcovCL` ("I have time to do it right"); low priority on Slurm (`--nice`), separate from 10-c to 10-e.
- Refits as 10-a (steps 1-8, `lm()` on the non-aliased columns), saves the full court- and group-clustered `vcovCL` matrices to `models/reg/ols_run4_vcov.rds`; checks coefficients and that the diagonals equal 10-a's SEs. `reuse_vcov` reruns the tests from the saved matrices without refitting.
- Tests: one per variable (H0 all its coefficients 0) plus court + judge_group together; one per court with >= 2 named judges (H0 its judges don't differ). Court-clustered F (k, courts - 1) only when every coefficient has a usable court SE and the block has full rank; otherwise group-clustered chi-squared. Bonferroni and B-H within each family. Writes `ols_run4_wald_tests.csv` (courts by code, no judge names).
- **Tested** on the synthetic data: diagonals matched 10-a's SEs (4.2e-15); `reuse_vcov` gave identical results; the planted judge effect (ilnd) was the only within-court test significant (p 7e-30; others 0.6-0.85); the reference-judge court (vid) used the "all 0" form.

### 115. `r/10-d_ols_bootstrap_run4.R`: the bootstrap also compared with the group-clustered sandwich SEs
- **Why** (Josh, 26 Nov 2026): both schemes resample consolidation groups, so they correspond to the group-clustered SEs; the combine step compared them only with the reported SE, which is court-clustered for most non-judge terms, mixing the clustering level with bootstrap vs formula.
- `combine` now also writes `se_sandwich_group`, its 95% CI (normal), and per scheme `se_ratio_group` and `width_ratio_group`; the printed summary shows both sets of ratios and each variable's SE type. The comparison with the reported SE is unchanged. The array tasks are unchanged (only `combine` differs).
- **Tested** on the synthetic resamples: group-SE ratios near 1 (e.g. removed from state court 1.14 SE, 1.07 width), against 1.31 / 0.93 for the reported court SE.

### 116. New script: `r/check_part2.sh` (status of the Part 2 jobs)
- **Why** (Josh, 26 Nov 2026): one command to check whether the 10-c holdout job, the 10-d bootstrap array and combine, and 10-f finished.
- Read-only bash script: the queue; jobs since yesterday; per job ID (default 2027364 and 2027365; others as arguments) the task states, tasks that didn't complete, peak memory, and log tails (for an array, the last line of each task's log and the tails of up to 3 logs that mention an error); logs from the last 2 days that mention an error; bootstrap chunk files (20 per scheme); the output files with time and size; the holdout-use log; the tails of the newest combine and Wald logs.
- **Tested** with fake `squeue`/`sacct` and fake logs and chunk files: it reported the failed and out-of-memory tasks, the error log, 3 of 20 chunks, and the missing outputs. Needs GNU `date` (FarmShare has it; the Mac doesn't).

### 117. New script: `r/02-c_data_checks_referrals.R` (who the referred judges are, and what referrals are for)
- **Why** (Josh, 29 Nov 2026): `any_referral` is only "the PACER header lists a referred judge" (SCALES PACER-tools `parse_pacer.py`: the "Referred to:" line), with no date or purpose. Josh's choices: sample from the OLS cases (training, ended in court, run 4), simple random; title + FJC directory for the judge type (not 01's magistrate list, which is learned from the referral lists); a narrow search with a wider one only where the narrow one finds nothing, never a bare mention of "magistrate"; rules on FarmShare plus a redacted sample for review.
- 10,000 cases with a referral (hash order). (1) Each referred name: magistrate / bankruptcy (title), district judge (title or an Article III surname of the court in the FJC directory), unidentified; and whether it is the assigned judge. (2) Docket entries: tier 1 "refer..." within 100 characters of judge / magistrate / MJ, 636(b), "order of reference"; tier 2 (cases with no tier-1 entry) "refer..." alone, designation, "for all pretrial matters", settlement conference, report and recommendation, 636(c), consent, "for all purposes"; tier 3 none. "Referred to as" and similar removed first. Categories (multi-label, with a primary in a fixed order): ended, whole case, all pretrial, dispositive, case type (Social Security, habeas, prisoner, IFP), discovery, settlement, other motion, case referred (no purpose), unclear. Per case: the first referral entry's category and days from filing; duration by that category.
- Review sample: 400 tier-1 and 100 tier-2 entries, with judge names (this case's, every referred judge of the court in the sample, the court's FJC surnames), party names, attorney names in parentheses, emails, phone numbers and case numbers replaced; case IDs replaced by a review ID (key kept on FarmShare). Outputs `checks/referrals_*.csv`; `referrals_entries.rds` and `referrals_review_key.rds` stay on FarmShare.
- **Tested** on 600 synthetic cases with planted referred judges (magistrate, a real district-judge surname, unidentified, bankruptcy, two names) and planted entries for each category, tier-2-only wording, "hereinafter referred to as", and a bare "before Magistrate Judge" minute entry: every type, tier and first category was recovered (the bare mention and "referred to as" gave tier 3); the 9 planted "ended" entries were found; no planted judge, party, attorney name, phone, email or case number was left in the review sample. Cases not ended in court were never sampled.

### 118. New script: `r/02-d_data_checks_no_referral.R` (magistrates on the docket of cases without a referral), and `r/referral_helpers.R`
- **Why** (Josh, 29 Nov 2026): how often a magistrate shows up on the docket when the header lists no referral (`any_referral` FALSE).
- 10,000 random cases from the OLS sample (training, ended in court) with no referral. Per case: an entry with the word "magistrate"; MJ / USMJ / M.J. (apart, since "MJ" can be other things); 02-c's tier-1 referral wording; the assigned judge is a magistrate (consent cases). Kinds of mention: consent / declination forms and 636(c), a magistrate assigned or paired at filing, a proceeding before the magistrate, an order signed by the magistrate, a report and recommendation, settlement, discovery, objections / appeals of a magistrate's ruling, the magistrate terminated, other. Tables by court, by docket length (longer dockets have more chances to mention anyone) and by duration band. Redacted review sample: one mentioning entry from each of 200 random cases (judge names also use the referred judges 02-c found, when its `referrals_entries.rds` is there). Outputs `checks/noreferral_*.csv`; the `.rds` files stay on FarmShare.
- **`r/referral_helpers.R`:** the name clean-up, the referral search patterns, the referral categories and the redaction, moved out of 02-c unchanged so 02-c and 02-d use the same rules. 02-c now sources it.
- **Tested:** 02-c's test (change 117) gave the same results after the move. 02-d on 800 synthetic cases (30% with a referral, never sampled) with one planted entry each (each kind, a referral, or no mention plus "hereinafter referred to as"), dockets of 3, 30 or 120 entries, and 10% assigned to a magistrate: every planted kind and referral was flagged (overlaps only where the wording does both, e.g. a settlement conference "before Magistrate Judge"), no mention in the "none" cases, all assigned magistrates found, no planted name left in the review sample.

### 119. Referral rules and redaction revised after the blind review (`r/referral_helpers.R`, 02-c, 02-d)
- **Why** (Josh, 29 Nov 2026): a subagent coded the 500-entry review sample from 02-c blind. The rules' primary category agreed on 230 of 336 entries that make a referral. Disagreements came from:
  - long scheduling orders ("Discovery due", "Dispositive Motions due" read as the purpose);
  - clerk tags on single motions ("Motions referred to Magistrate Judge"), the largest group;
  - consent notices read as whole-case referrals.

  50 of 500 entries weren't about a referral. The redaction turned "settlement" into [JUDGE] in 33 entries, because a referred "Settlement Judge" put the word on the judge list. About 40 attorney names and a few party names, staff names and one address got through.
- **Rules:**
  - Categories are read from the **referral clause**: from the start of the sentence with the referral word to 220 characters after it.
  - Each entry has a **level**: "motion" (a clerk's tag on a filed motion, or an order referring one motion, with the purpose taken from the motion's own name, IFP and discovery first) or "case".
  - **at_filing** (0–1 days) is recorded.
  - New **consent_notice** category; **whole_case** only for an actual referral of the whole case.
  - "Excluding dispositive motions" is not dispositive; other_motion is now **nondispositive_motion**.
  - More phrases are not referrals: "Internal deadline for referral to judge", "refer to image / standing order", fee and registration notices, "referred to the Chief Judge", "referred to the proper judge", "referred … for approval", and a cited earlier order ("re 12 … Order Referring Case").
  - Mail receipts and returned mail are dropped.
  - 02-c's per-case summary is the first **case-level** referral, or "(motion referrals only)" / "(only ended or consent-notice entries)" / "(no referral language)".
- **Redaction:**
  - Docket words (settlement, conference, master, list, ...) are never treated as names.
  - Counsel names come from the counsel table.
  - Filer tags like (aty,Surname, First) are removed, and so are street addresses and P.O. boxes.
  - Review text is now up to 1,000 characters, plus the redacted referral clause.
- **02-d:** referral-language entries in no-referral cases are classified the same way. New table `noreferral_4_referral_language.csv` gives cases with a case-level referral entry, and cases with motion-level ones only. New review sample `noreferral_review_referral_language.csv`: one referral-language entry from each of 200 random cases (possible referrals the header misses).
- **Tested:**
  - **02-c, on 900 synthetic cases** with every pattern above planted (motion tags, a scheduling order with a mediation referral, all-pretrial plus a consent suggestion, a real consent referral, a consent notice, a Minnesota-style initial assignment, C.D. Cal "for all further proceedings. Discovery referred", fee notice, internal deadline, mail receipt, a "Settlement Judge", counsel names, filer tags, an address):
    - all 574 planted referral entries got the expected level and category;
    - none of the non-referral entries was matched;
    - no planted name, contact detail or address was left, and "settlement" was kept.
  - **02-d's test:** all planted case- and motion-level referrals were found; no names were left.
  - **Rescored on the 500 reviewed entries** (redacted text, so the 33 entries without "settlement" still count against it): agreement with the review on entries that make a referral went from 230 to 255 of 336. Entries the review called not a referral and that the rules still match went from 50 to 12 of 50; 5 of the 336 real referrals are no longer matched.

### 120. New script: `r/02-e_referrals_by_court.R` (referrals and magistrate assignments by court)
- **Why** (Josh, 29 Nov 2026): to see how referrals are spread across courts, after the finding that 1.4% of referred cases are assigned to a magistrate against 17.9% of the others.
- On the OLS sample (training, ended in court), per court: cases, % referred, % assigned to a magistrate, % both, % neither, and the median duration with and without a referral. A summary of the spread is printed: quantiles across courts, courts under 10% or over 90% referred, and courts with more magistrate assignments than referrals. When 02-c's `referrals_entries.rds` is there, a second table gives each court's mix of first case-level referral purposes in 02-c's sample, blank under 30 sampled cases, plus the share made at filing. Outputs `checks/referrals_by_court.csv` and `checks/referrals_by_court_purpose.csv` (court codes and counts only).
- **Tested** on 3,000 synthetic cases in 4 courts with planted referral rates (90%, 50%, 30%, 5%), magistrate assignments only among non-referred cases, and 50 cases not ended in court (left out):
  - the referred shares matched the planted data exactly;
  - the purpose table was produced from the test's 02-c output.

### 121. New script: `r/10-g_check_weak_blocks.R` (why two blocks' bootstrap SEs don't match the sandwich)
- **Why** (Josh, 2 Dec 2026): in 10-d, `diversity_residence` and `jurisdictionDiversity` all have sandwich SEs of about 1.08 and are missing in about 5% of resamples, with a bootstrap SE about 2.5 times larger. `defendant_firm_appeared` "rank 161-180" has a bootstrap SE about 2.7 times its group-clustered SE. This script checks the suspected causes.
- Refits 10-a's model in memory (10-a's steps 1-8; none of 10-a's outputs is rewritten), then:
  - **(1) diversity:** cross-tabs jurisdiction against the residence class; counts the cases where "jurisdiction = Diversity" and "residence is not 'not diversity'" disagree, by consolidation group and court; lists the 5 smallest eigenvalues of X'X (columns scaled to length 1) and the columns that load on each; for the weakest direction involving `diversity_residence`, counts the cases that identify it; compares exp(-groups) with the share of resamples where the block was missing.
  - **(2) influence:** for rank 161-180, and for rank 141-160 and `jurisdictionDiversity` to compare, gives each consolidation group's influence on the coefficient (the sandwich variance is the sum of their squares): the share from the top 1, 5, 10 and 50 groups, the top groups' size and court, and the same by court. It also refits exactly without the top 1, 5 and 10 groups, gives the level's cases by court and the share before its most common judge (not named), and the mean residual by court. It then finds which of the 20 BCG "161-180" firms appear among those cases' counsel (any counsel in the case, so approximate), with each firm's top court and mean residual. Firms appear as letters; the names are only in the .rds.
  - **(3)** cross-tabs the aliased "no defendant listed" level against `first_defendant_type`.
- Outputs, in `checks/`: `weak_blocks_eigen.csv`, `weak_blocks_influence.csv`, `weak_blocks_by_court.csv`, `weak_blocks_firms.csv` and `weak_blocks.rds`. They contain court codes, counts and shares only; judge columns appear as `judge_group[col N]`. Batch job: 1 CPU, 32 GB. The submit line wraps the command in `bash -lc '...'`: the first two submissions (2 Dec) failed with `module: not found`, because `--wrap` runs under plain `sh`.
- **Tested** on 4,640 synthetic cases (10-a's test data). The test planted 3 cases with a residence pair and no diversity jurisdiction, and a rank 161-180 level with a +1.0 log shock in one court (one firm's cases only) and a -0.6 shock in another. Results:
  - the script found the 3 cases, in 3 groups, as the only support of the weakest direction (exp(-3) = 5.0%);
  - it put 56% and 43% of the court-level variance in the two shocked courts;
  - it identified the planted firm as appearing in one court only, with a mean residual of +0.8;
  - no judge names appeared in the outputs.

### 122. New script: `r/10-h_aipw_top20.R` (AIPW: top-20 defense firm vs a firm not on the BCG list, with judges)
- **Why** (Josh, 2 Dec 2026): for 4(b)-(d), a doubly robust estimate of the relationship between a top-20 defense firm and duration that doesn't depend on OLS's linear form. Binary treatment, restricted control group, judges included.
- **Cases:** training cases that ended in court whose `defendant_firm_rank` is "rank 1-20" (treated) or "not in list" (control: counsel appeared, firm not on the BCG list). "No counsel listed" is left out, because a defendant whose lawyer never appeared is partly an outcome (defaults, early dismissals). **Outcome:** log(1 + duration).
- **Covariates fixed at filing only:**
  - included: counts, year, month, weekday, court, nature of suit, cause, jurisdiction, arrival route, class action, IFP, diversity residence, county class, plaintiff and defendant type, plaintiff firm, .org attorney, and `judge_group` and `judge_type` (with 10-a's run 4 recode);
  - left out because they can follow the hiring: jury demand, related case, consolidation role, TRO/PI, amicus, referral; and `defendant_pro_se`.
- **Method:** 5-fold cross-fitting by consolidation group. Propensity and the two outcome models use cross-validated lasso (glmnet; `AIPW_ALPHA` changes alpha) or XGBoost (`xgb` argument). Propensity is clipped to [0.01, 0.99]. The script reports:
  - ATT, ATE, and ATE on the overlap region 0.05-0.95;
  - for comparison: Hajek IPW ATT, the raw difference, and OLS with the same covariates;
  - SEs from influence values: plain, court-clustered (t on courts - 1 df) and group-clustered;
  - propensity quantiles, an overlap plot, and standardized mean differences raw and after ATT weighting (judge columns anonymized).
- **Outputs:** `models/reg/aipw_top20_<learner>_{summary,balance,overlap}.csv`, `.rds`, and `plots/aipw_top20_<learner>_propensity.png`. Batch job: 4 CPUs, 32 GB.
- **Tested** on 4,534 synthetic cases. Treatment was planted to be likelier in one court, one nature of suit and one judge per court, all of which also lengthen cases; true effect +0.30. The raw difference was 0.59. Estimates recovered the planted effect:
  - glmnet: AIPW ATT 0.288, ATE 0.313, OLS 0.294;
  - XGBoost: AIPW ATT 0.315, ATE 0.270 (overlap region 0.296);
  - balance: largest |SMD| fell from 0.47 to 0.06 after weighting;
  - no judge names in the outputs.

### 123. New script: `r/10-i_ie_regression_top20.R` (interacted-effects regression, lecture 14 slides 13-24)
- **Why** (Josh, 2 Dec 2026): to estimate how the top-20 firm effect varies, with the course's interacted-effects (IE) regression: Y ~ W + X + W x (Z - mean Z).
- **Same setup as 10-h:** the same cases, treatment, restricted control group and filing-time covariates, with judges as main effects (it runs 10-h's data steps).
- **The modifiers Z, each centered at its sample mean:**
  - nature-of-suit group (contract, real property, torts, civil rights, labor, IP, securities, consumer credit, other);
  - diversity jurisdiction;
  - removed from state court;
  - class action;
  - log(1 + plaintiffs) and log(1 + defendants);
  - county class (urban, suburban, rural, out of state, other).
- **Two specifications:**
  - "filing", the seven modifiers above;
  - "with_consolidated", which adds `is_consolidated` as a main effect and a modifier. Consolidation can come after the firm is hired (slide 7), so this one is for comparison only.
- **Reported (court-clustered SEs with the HC1 factor; t on courts - 1 df; group-clustered too):**
  - beta_W (the ATE at mean Z) and the implied ATT;
  - each W x Z coefficient with its t-test, plus Bonferroni and B-H across the interactions;
  - Wald tests of all interactions jointly and of each multi-column modifier;
  - the CATE at each modifier level with the others at their means (counts at 1, 2, 5, 10).
- Modifiers that don't vary among treated or controls are left out, and the script says so.
- **Outputs:** `models/reg/ie_top20_{coefficients,wald,cate}.csv`. Batch job: 1 CPU, 32 GB.
- **Tested** on 4,669 synthetic cases with planted W x diversity +0.40 and W x removed -0.30 (other interactions 0), and ATE at the means 0.175. Estimates:
  - W x diversity 0.397 and W x removed -0.297, both significant after B-H;
  - beta_W 0.171; implied ATT 0.171 (planted 0.171);
  - CATE for diversity yes/no 0.473 / 0.076 (planted 0.480 / 0.080);
  - the other interactions near 0; class action came out at 0.054 (raw p 0.026, not significant after B-H);
  - the consolidation interaction about 0.

### 124. New script: `r/10-h_moed_group.R` (what the big E.D. Mo. group behind "rank 161-180" is)
- **Why** (Josh, 2 Dec 2026): 10-g found one consolidation group of 1,136 moed cases, all in `defendant_firm_appeared` "rank 161-180", carrying 25% of that coefficient's group-clustered variance; one firm on the 161-180 list appears in 1,187 of the level's cases, 97.6% in moed. Josh asked which defendant it is.
- For the OLS sample (training, ended in court) in that court and level, finds the largest consolidation group (built as in 10-a) and prints its consolidation role, MDL flag, nature of suit, cause, jurisdiction, party types, plaintiff firm size, judge type, referral, filing dates, number of distinct judges (not named), party counts and median duration against the court's other cases. Then it prints the 5 most common first-listed defendant names. **Printed to the terminal only, nothing is saved** (an exception to the no-party-names rule that Josh asked for). `GROUP_COURT` / `GROUP_LEVEL` change the court and level.
- **Tested** on the fake project (ilnd, "rank 1-20"), and the defendant query was checked against the fake parties table.

### Suggested but not made (Josh's decision)
- **Party `raw_info` may contain addresses.** This is the text PACER shows under a party's name, and for people representing themselves it can include an address and phone number. Kept unchanged, which fits the decision above to keep contact information.
- **Unreadable event-log rows.** `03_convert_eventlog.sh` leaves rows the CSV reader can't parse out of `eventlog.parquet` and lists them in `profiles/eventlog.rejected_lines.csv`. Kept unchanged; check that this count is small after the first real run.

### How these changes were tested
On a Mac, with a small fake archive (one good case, one case with an invalid character in its docket text, one `.txt` file):
- The good case produced one row in each table. The bad case produced no rows in any table and appeared in `parse_errors.csv`.
- The skipped `.txt` file was reported, and the 676,809 warning was printed.
- An archive containing no `.json` files stopped with an error.
- A truncated archive stopped `01_check_files.sh` with the `STOP` message.

None of this has been run on the real files or on FarmShare.
