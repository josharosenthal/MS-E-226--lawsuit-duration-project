# =============================================================================
# referral_helpers.R — shared by 02-c_data_checks_referrals.R and 02-d_data_checks_no_referral.R
# (changes 118-119): name clean-up, the referral search patterns, how a referral entry is
# classified, and the redaction of docket text for the review samples. Sourced, not run alone.
# redact() uses three objects the calling script defines: pn (party names: ucid, name), cn
# (counsel names: ucid, name) and court_words (per court, judge-name words to remove anywhere).
#
# Change 119 (after the blind review of 500 entries, 29 Nov 2026):
#   - categories are read from the REFERRAL CLAUSE (from the start of the sentence with the referral
#     wording to 220 characters after it), not the whole entry: long scheduling orders list
#     "Discovery due", "Dispositive Motions due", "Pretrial Conference" that are not the purpose
#   - each entry gets a LEVEL: "motion" (a referral of one motion: the clerk's "Motions referred to
#     Magistrate Judge" tag on a filed motion, or an order referring a motion) or "case"; a
#     motion-level entry's purpose comes from the motion's own name (an extension of time to answer a
#     motion to dismiss is a non-dispositive motion), and at_filing (0-1 days from filing)
#   - more phrases that are not referrals: "Internal deadline for referral to judge", "refer to
#     image / the order / standing order / local rule", unpaid fee and attorney registration notices
#     ("will be referred to the assigned judge"), "referred to the Chief Judge" (reassignment),
#     mail receipts
#   - whole_case only for a referral of the whole case (all proceedings, all purposes, entry of final
#     judgment, the parties' consent), not consent notices or forms, which are consent_notice
#   - "excluding dispositive motions" is not dispositive; "Motions referred" etc. no longer make an
#     entry "other_motion" - the category is now nondispositive_motion, as in the review
#   - redaction: docket words (settlement, conference, master, list, ...) are never treated as names
#     (a referred "Settlement Judge" had turned every "settlement" into [JUDGE]); counsel names from
#     the counsel table; filer tags like (aty,Surname, First) and (crt,Surname, F); street addresses
# =============================================================================

norm_words <- function(x) {                     # same clean-up as 01_build_features.R
  x <- iconv(enc2utf8(as.character(x)), from = "UTF-8", to = "ASCII//TRANSLIT", sub = "")
  x <- tolower(gsub("['`^~\"]", "", x))
  x <- gsub("[^a-z ]", " ", x)
  w <- strsplit(trimws(gsub(" +", " ", x)), " ")[[1]]
  setdiff(w, c("judge", "honorable", "hon", "chief", "senior", "district", "us", "u", "s", "the",
               "presiding", "jr", "sr", "ii", "iii", "iv", "united", "states", "court", "of",
               "magistrate", "mag", "bankruptcy", "mj", "usmj"))
}

# Phrases removed before searching ("referred to as", "refer to the exhibit", ...)
not_ref <- paste0("(referred|refer) to (herein |hereafter |hereinafter )?as\\b|(hereinafter|herein|hereafter|above|previously|otherwise) referred|",
                  "referred to (herein|above|below|in)\\b|as referred to|",
                  "refer(s|red)? to (the |a )?(docket|document|doc\\.|exhibit|paragraph|page|section|attached|above|below|motion|order|image|court'?s|standing order|local rule|judge'?s)\\b|",
                  "internal deadline for referral[^.;)]*|",
                  "(will|shall|may) be referred to the (assigned |presiding )?(district )?(judge|court)\\b|",
                  "referred to (the )?chief (district )?judge( for (re)?assignment)?|",
                  "referred to (the )?(proper|correct|appropriate) (district |magistrate )?judge|",
                  "referred to (the )?(assigned |presiding )?(district )?judge( \\S+){0,3} for (his |her |their )?approval|",
                  "expedite referral")
# A cited earlier order ("re 12 Notice of Court Practice, Order Referring Case to Judge", "Mailed a copy
# of 55 Amended Order Referring Case ...") is not a new referral: its title is removed when a document
# number comes before it in the same sentence
cited_order <- "(\\b\\d{1,4}\\s[^.;]{0,120}?)(amended )?(order (referring|of reference|of referral)|referral order)[^,;.]*"
# Entries that are never a referral, whatever they say (mail receipts, returned mail)
not_entry <- "^\\W*(return receipt|mail returned|receipt\\b|undeliverable|certified mail)"

# Tier 1 (narrow) and tier 2 (wider) referral language; a bare "magistrate" never counts
judge_w <- "\\b(judge|magistrate|mj|usmj|m\\.j)\\b"
narrow <- paste0("\\brefer(red|ring|ral|rals|s)?\\b.{0,100}", judge_w, "|", judge_w, ".{0,100}\\brefer(red|ring|ral|rals|s)?\\b|",
                 "636\\s*\\(?\\s*b|order of reference|reference to (the )?(magistrate|judge)")
wide <- paste0("\\brefer(red|ring|ral|rals)?\\b|designat\\w*.{0,60}(judge|to hear|to conduct)|",
               "\\bfor (all )?pre-?trial (matters|proceedings|purposes|management)|settlement conference|",
               "report and recommendation|findings and recommendation|recommended disposition|",
               "636\\s*\\(?\\s*c|consent\\w* to (proceed|the jurisdiction|jurisdiction|disposition|have)|for all purposes")

# The referral clause(s) of an entry: from the start of the sentence with the referral word (at
# most 100 characters back) to 220 characters after the match; several clauses joined by " | "
referral_clause <- function(low) vapply(low, function(x) {
  m <- gregexpr(paste0(narrow, "|", wide), x, perl = TRUE)[[1]]
  if (m[1] < 0) return("")
  out <- character(0)
  for (k in seq_along(m)) {
    s <- m[k]; e <- s + attr(m, "match.length")[k] - 1
    # anchor on the referral word itself ("Judge X ... Discovery referred" starts at "Discovery", not "Judge")
    a <- regexpr("refer|636|reference|designat|pre-?trial|settlement|recommend|consent|purposes", substr(x, s, e), perl = TRUE)
    if (a > 0) s <- s + a - 1
    pre <- substr(x, max(1, s - 100), s - 1)
    b <- gregexpr("(\\. |; |: |\\) )", pre, perl = TRUE)[[1]]
    st <- if (b[1] > 0) max(1, s - 100) + tail(b, 1) + 1 else max(1, s - 100)
    out <- c(out, substr(x, st, min(nchar(x), e + 220)))
  }
  paste(unique(out), collapse = " | ")
}, "", USE.NAMES = FALSE)

# Categories of a referral clause; "primary" = the first that matches, in this order
consent_notice_pat <- "right to consent|notice of (the )?availability|consent (and|/|or) ?(declination|referral) forms?|consent forms?|declination|encouraged to consider consent|\\bao ?85\\b|rule 73|(do|did) not consent|not consented|ib 2-2"
cats <- c(
  ended        = "(referral|reference)\\b.{0,40}(terminat|vacat|withdr|rescind)|rescind\\w* (the )?order of reference|no longer referred|terminat\\w*.{0,40}\\breferral|remove\\w* .{0,20}referral",
  whole_case   = "(for|conduct) (any and )?all (further |remaining )?(proceedings|purposes)|entry of (a )?final judgment|(parties|all parties) (have |having )?(consented|consent to)|upon (the )?consent|consent of (the |all )?parties|referred.{0,80}636\\s*\\(?\\s*c|636\\s*\\(?\\s*c\\s*\\)?.{0,80}referred",
  all_pretrial = "(all|general|full) pre-?trial|pre-?trial (matters|management|proceedings|purposes|supervision)|non-?dispositive|\\bndispo\\b|case management|scheduling (order|conference)|status conference|rule 16|further progression|636\\s*\\(?\\s*b\\s*\\)?\\s*\\(?\\s*1\\s*\\)?\\s*\\(?\\s*a\\b|standing (referral )?order",
  dispositive  = "(?<!excluding )(?<!except )(?<!other than )(?<!non-)(?<!non)dispositive(?! motions? (are |shall be )?(due|filed|deadline))|report and recommendation|findings and recommendation|recommended disposition|\\br ?& ?r\\b|summary judgment|motion to dismiss|judgment on the pleadings|default judgment|inquest|remand|injunction|restraining order|636\\s*\\(?\\s*b\\s*\\)?\\s*\\(?\\s*1\\s*\\)?\\s*\\(?\\s*b\\b",
  case_type    = "social security|commissioner of social|\\bssa\\b|disability (insurance )?benefits|habeas|\\b225[45]\\b|prisoner|\\b1915a?\\b|screening|in forma pauperis|\\bifp\\b|administrative record|\\berisa\\b",
  discovery    = "discover|motion to compel|protective order|deposition|subpoena|privilege",
  settlement   = "settlement|mediat|\\badr\\b|alternative dispute|early neutral|\\bene\\b|\\bvdrp\\b",
  nondispositive_motion = "\\bmotion|\\bfees?\\b|\\bcosts\\b|sanction|extension|pro hac vice|withdraw",
  consent_notice = consent_notice_pat,
  case_referred_unspecified = "referring (the )?(case|action|matter)|(case|action|matter) (is |was |hereby )?(re-?)?referred|refer(red|ring)? (the |this )?(case|action|matter)\\b|order of reference|initial case assignment|casref|\\band (is |was )?referred to (the )?(u\\.?s\\.? |united states )?magistrate")
cat_names <- c(names(cats), "unclear")

# Motion level: the clerk's tag on a filed motion, or an order referring one motion
motion_level_pat <- paste0("motions? (\\(s\\) )?referred|motion\\(s\\) referred|motion referral|referred motion|referring (the )?(\\d+ )?(\\w+ )?motion|",
                           "motion.{0,60}\\b(is|are) (hereby )?referred|now pending before the (usmj|magistrate)|action required by magistrate|",
                           "^\\W*(\\d+\\s+)?((joint|unopposed|opposed|consent(ed)?|emergency|ex parte|amended|renewed|second|first|partial|cross)[ -]+)*",
                           "(motion|memorandum|response|reply|brief|objection|stipulation|letter|request|application|petition)\\b.{0,600}\\(?referred to")
motion_purpose <- function(low) vapply(low, function(x) {
  nm <- regmatches(x, regexpr("\\bmotion\\b.{0,140}", x, perl = TRUE)); if (!length(nm)) nm <- x
  if (grepl(cats[["case_type"]], nm, perl = TRUE)) return("case_type")
  if (grepl(paste0(cats[["discovery"]], "|rule 26|rule 35|disclosure"), nm, perl = TRUE)) return("discovery")
  if (grepl("^motion\\W*(for|to) (an? )?(extension|enlargement|extend|leave|continu|stay|withdraw|amend|seal|appear|admission|substitut|reschedul|expedite|exceed|file)|pro hac vice", nm, perl = TRUE)) return("nondispositive_motion")
  for (k in c("dispositive", "settlement")) if (grepl(cats[[k]], nm, perl = TRUE)) return(k)
  "nondispositive_motion"
}, "", USE.NAMES = FALSE)

# Classify entries: low = lower-case text (not_ref already removed); days = days from filing.
# Returns a data frame: clause, level, at_filing, one logical column per category, primary, categories.
classify_referrals <- function(low, days) {
  cl <- referral_clause(low)
  lev <- ifelse(grepl(motion_level_pat, low, perl = TRUE), "motion", "case")
  out <- data.frame(clause = cl, level = lev, at_filing = !is.na(days) & days >= 0 & days <= 1, stringsAsFactors = FALSE)
  for (k in names(cats)) out[[k]] <- grepl(cats[[k]], cl, perl = TRUE)
  # whole_case never for a consent notice or a settlement-only referral
  out$whole_case <- out$whole_case & !grepl(paste0(consent_notice_pat, "|settlement conference only|purpose of (holding )?a settlement|mediat"), cl, perl = TRUE)
  out$primary <- apply(as.matrix(out[, names(cats)]), 1, function(z) if (any(z)) names(cats)[which(z)[1]] else "unclear")
  mp <- motion_purpose(low)
  out$primary[lev == "motion" & !out$ended] <- mp[lev == "motion" & !out$ended]
  out$categories <- apply(as.matrix(out[, names(cats)]), 1, function(z) if (any(z)) paste(names(cats)[z], collapse = "; ") else "unclear")
  out
}

esc <- function(x) gsub("([][{}()+*^$|\\\\?.])", "\\\\\\1", x)
common <- c("inc", "corp", "corporation", "llc", "ltd", "company", "co", "united", "states", "america", "department",
            "city", "county", "state", "of", "the", "and", "national", "bank", "insurance", "services", "group", "et", "al",
            "commissioner", "social", "security", "administration", "secretary", "plaintiff", "defendant", "doe", "john", "jane",
            "esq", "attorney", "attorneys", "law", "office", "offices", "firm", "general", "public", "defender", "pro", "se")
# Docket words that are never treated as a name, even when they appear in a judge or party name
docket_words <- c("settlement", "conference", "mediation", "mediator", "judge", "magistrate", "discovery", "pretrial", "motion",
                  "motions", "order", "orders", "referral", "referred", "refer", "case", "cases", "court", "status", "hearing", "trial",
                  "district", "notice", "consent", "report", "recommendation", "schedule", "scheduling", "special", "master",
                  "duty", "week", "program", "clerk", "minute", "entry", "text", "only", "standing", "initial", "assignment",
                  "assigned", "panel", "list", "patent", "civil", "division", "chambers", "senior", "chief", "magistrates",
                  "staff", "attorney", "counsel", "unknown", "none", "other", "duty", "pool", "judges", "visiting")
redact <- function(txt, ucid, judge, referred, court) {
  x <- txt
  x <- gsub("[[:alnum:]._%+-]+@[[:alnum:].-]+\\.[a-z]{2,}", "[EMAIL]", x, ignore.case = TRUE)
  x <- gsub("\\(?\\d{3}\\)?[ .-]?\\d{3}[ .-]\\d{4}", "[PHONE]", x)
  x <- gsub("\\b\\d{1,2}:\\d{2}-?[a-z]{2,4}-?\\d{2,6}(-[a-z]{2,4})*\\b|\\b\\d{2}-[a-z]{2,4}-\\d{2,6}\\b", "[CASE NO]", x, ignore.case = TRUE)
  x <- gsub("\\b\\d{1,6} ([A-Z][A-Za-z.]*\\s){1,4}(Street|St|Avenue|Ave|Road|Rd|Boulevard|Blvd|Drive|Dr|Lane|Ln|Court|Ct|Way|Place|Pl|Parkway|Pkwy|Highway|Hwy|Circle|Cir|Terrace|Trail)\\b\\.?(,? (Suite|Ste|Apt|Unit|#)\\.? ?\\w+)?", "[ADDRESS]", x, perl = TRUE)
  x <- gsub("\\bP\\.? ?O\\.? Box \\d+", "[ADDRESS]", x, ignore.case = TRUE)
  # Filer / clerk tags and names in parentheses: (aty,Surname, First) (crt,Surname, F) (Smith, John A.)
  x <- gsub("\\(\\s*[a-z]{2,6}\\s*,\\s*[A-Z][A-Za-z' -]+(,\\s*[A-Z][A-Za-z.' -]*)?\\)", "([NAME])", x, perl = TRUE)
  x <- gsub("\\(([A-Z][A-Za-z'-]+), ([A-Z][A-Za-z.' -]+)\\)", "([NAME])", x, perl = TRUE)
  # Names after a judicial title (Magistrate Judge Jane Q. Smith, Hon. Smith, MJ Smith, Judge Smith-Jones)
  # (a capitalised word that is a common docket word - Report, Order, Pretrial, ... - ends the name)
  tok <- "(?!(?i:report|recommendation|order|motion|for|all|pretrial|discovery|settlement|conference|case|referral|re|to|the|in|on|is|was|and|hearing|status|scheduling|regarding|pursuant|with|of|only|as|per)\\b)[A-Z][A-Za-z'-]*\\.?\\s*"
  x <- gsub(paste0("((Judge|Hon\\.?|Honorable|Justice|MJ|USMJ|M\\.J\\.|JUDGE|HON\\.?|HONORABLE)\\s+)(", tok, "){1,4}"), "\\1[JUDGE] ", x, perl = TRUE)
  # Judge names anywhere in the text: this case's assigned and referred judges, every referred
  # judge in the sample from the same court, and the surnames of the court's Article III judges (FJC)
  jw <- unique(c(unlist(lapply(c(judge, referred), norm_words)), court_words[[court]]))
  jw <- setdiff(jw[nchar(jw) >= 3], docket_words)
  for (w in jw) x <- gsub(paste0("\\b", esc(w), "\\b"), "[JUDGE]", x, ignore.case = TRUE, perl = TRUE)
  # This case's parties and counsel: the full name, then each distinctive word of 4+ letters
  for (tab in list(list(pn, "[PARTY]"), list(cn, "[NAME]"))) {
    for (p in unique(tab[[1]]$name[tab[[1]]$ucid == ucid])) {
      p <- trimws(p); if (is.na(p) || nchar(p) < 3) next
      x <- gsub(esc(p), tab[[2]], x, ignore.case = TRUE, perl = TRUE)
      pw <- setdiff(unique(tolower(unlist(strsplit(gsub("[^A-Za-z' -]", " ", p), "[ ]+")))), c(common, docket_words))
      for (w in pw[nchar(pw) >= 4]) x <- gsub(paste0("\\b", esc(w), "\\b"), tab[[2]], x, ignore.case = TRUE, perl = TRUE)
    }
  }
  gsub("( *\\[(JUDGE|PARTY|NAME)\\])+", " [\\2]", x, perl = TRUE)
}
