#!/bin/sh
# job-hunter duplicate check for Mac (and Linux / Git Bash). dupes.ps1 has the same rules for Windows.
# Usage: sh dupes.sh <data folder> '<company>' '<title>' '<url>' [--submitted-only]
# Compares one job with every row of applications.csv and prints:
#   DUPLICATE     same posting URL (with the same company or a similar title), the same requisition code at
#                 the same company, or the same company with the same seniority and a similar title (a repost counts)
#   EARLIER       a duplicate-looking row whose status is skipped or failed (re-judge it, using its reason)
#   SAME COMPANY  other openings at that company, for information only (judge each opening on its own)
# By default duplicates of submitted, ready and needs-you rows count. With --submitted-only (use it right before
# submitting, so the job's own ready row doesn't match) only submitted rows count.
# Prints "none" when nothing matches. Exit 1 when any DUPLICATE is printed, else 0.
# Plain POSIX sh + awk only (no gawk extensions, no regex intervals), so it runs on a stock Mac.
# shortcut: one CSV record per line (a note with a line break inside splits its row); fine for applications.csv.
data="$1"
[ -f "$data/applications.csv" ] || { echo "no applications.csv in $data"; exit 2; }
JH_COMPANY="$2" JH_TITLE="$3" JH_URL="$4" JH_SUBMITTED_ONLY="$5" awk '
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function clear(a,    k) { for (k in a) delete a[k] }
function csvsplit(line, f,    n, i, c, field, q) {   # one CSV line -> f[1..n]; handles "" escapes
  n = 1; field = ""; q = 0
  for (i = 1; i <= length(line); i++) {
    c = substr(line, i, 1)
    if (q) {
      if (c == "\"") { if (substr(line, i + 1, 1) == "\"") { field = field "\""; i++ } else q = 0 }
      else field = field c
    } else if (c == "\"") q = 1
    else if (c == ",") { f[n++] = field; field = "" }
    else field = field c
  }
  f[n] = field
  return n
}
function words(s, out,    n, m, i, k, t, parts, np) {   # -> out[1..n]
  s = tolower(s)
  gsub(/node\.js/, "node", s); gsub(/react\.js/, "react", s); gsub(/next\.js/, "next", s); gsub(/nest\.js/, "nest", s)
  gsub(/&/, " and ", s); gsub(/[^a-z0-9]+/, " ", s)
  n = 0; m = split(s, t, " ")
  for (i = 1; i <= m; i++) {
    if (t[i] == "") continue
    if (t[i] in SYN) { np = split(SYN[t[i]], parts, " "); for (k = 1; k <= np; k++) out[++n] = parts[k] }
    else out[++n] = t[i]
  }
  return n
}
function ckey(name, key,    w, n, i, k) {
  n = words(name, w); k = 0
  for (i = 1; i <= n; i++) if (!(w[i] in CFILL)) key[++k] = w[i]
  if (k == 0) for (i = 1; i <= n; i++) key[++k] = w[i]
  return k
}
function joined(a, n,    i, s) { s = ""; for (i = 1; i <= n; i++) s = s (i > 1 ? " " : "") a[i]; return s }
function same_company(a, b,    ka, kb, na, nb, n, i) {
  na = ckey(a, ka); nb = ckey(b, kb)
  if (na == 0 || nb == 0 || (joined(ka, na) in UNKNOWN) || (joined(kb, nb) in UNKNOWN)) return 0
  n = na < nb ? na : nb
  for (i = 1; i <= n; i++) if (ka[i] != kb[i]) return 0
  return 1   # token prefix either way: "acme" matches "acme softwares"
}
function sorted_keys(a,    k, arr, n, i, j, tmp) {
  n = 0; for (k in a) arr[++n] = k
  for (i = 2; i <= n; i++) { tmp = arr[i]; for (j = i - 1; j >= 1 && arr[j] > tmp; j--) arr[j + 1] = arr[j]; arr[j + 1] = tmp }
  return joined(arr, n)
}
function tparts(t, rest,    w, n, i, sen) {   # fills rest[word]; returns the seniority words, sorted
  gsub(/\([^)]*\)/, " ", t)
  n = words(t, w)
  for (i = 1; i <= n; i++) {
    if (w[i] in TFILL) continue
    if (w[i] in SEN) sen[w[i]] = 1; else rest[w[i]] = 1
  }
  return sorted_keys(sen)
}
function similar(a, b,    ra, rb, k, u, x) {
  if (tparts(a, ra) != tparts(b, rb)) return 0
  u = 0; x = 0
  for (k in ra) { u++; if (k in rb) x++ }
  for (k in rb) if (!(k in ra)) u++
  return u > 0 && x / u >= 0.6
}
function clean_url(u,    i, q, base, n, p, eq, out) {   # keep the query, drop the fragment and tracking keys
  u = tolower(trim(u)); sub(/#.*/, "", u)
  i = index(u, "?"); q = ""
  if (i) { q = substr(u, i + 1); base = substr(u, 1, i - 1) } else base = u
  sub(/\/+$/, "", base)
  out = ""; n = split(q, p, "&")
  for (i = 1; i <= n; i++) {
    eq = index(p[i], "=")
    if (!eq || substr(p[i], eq + 1) == "" || substr(p[i], 1, eq - 1) ~ TRACK) continue
    out = out (out == "" ? "" : "&") p[i]
  }
  return out == "" ? base : base "?" out
}
function codes(s, set,    t, n, i, L) {   # requisition codes like ab01783: 1-4 letters, then 4+ digits
  s = tolower(s); gsub(/[^a-z0-9]+/, " ", s)
  n = split(s, t, " ")
  for (i = 1; i <= n; i++) {
    if (t[i] !~ /^[a-z]+[0-9]+$/) continue
    match(t[i], /^[a-z]+/); L = RLENGTH
    if (L <= 4 && length(t[i]) - L >= 4) set[t[i]] = 1
  }
}
function addset(set, list,    t, n, i) { n = split(list, t, " "); for (i = 1; i <= n; i++) set[t[i]] = 1 }
BEGIN {
  addset(CFILL, "pvt private ltd limited inc llc llp plc corp corporation co company the india technologies technology tech software softwares services service solutions systems labs global group consulting infotech it")
  addset(UNKNOWN, "confidential stealth undisclosed")
  addset(SEN, "senior junior lead staff principal intern trainee associate head manager architect i ii iii iv 1 2 3")
  addset(TFILL, "and of for the with a an in at to")
  SYN["sr"] = "senior"; SYN["jr"] = "junior"; SYN["fullstack"] = "full stack"; SYN["nodejs"] = "node"; SYN["reactjs"] = "react"
  SYN["nextjs"] = "next"; SYN["nestjs"] = "nest"; SYN["dev"] = "developer"; SYN["engr"] = "engineer"; SYN["engg"] = "engineer"
  TRACK = "^(utm_.*|trackingid|refid|ref|src|source|logstr|position|pagenum|currentjobid|dcr_ci)$"
  company = ENVIRON["JH_COMPANY"]; title = ENVIRON["JH_TITLE"]; url = ENVIRON["JH_URL"]
  if (ENVIRON["JH_SUBMITTED_ONLY"] == "--submitted-only") COUNTED["submitted"] = 1
  else addset(COUNTED, "submitted ready needs-you")
  myurl = clean_url(url); codes(title " " url, MYC)
}
{ sub(/\r$/, "") }
FNR == 1 { clear(h); n = csvsplit($0, h); for (i = 1; i <= n; i++) col[trim(h[i])] = i; next }
trim($0) != "" {
  clear(f); csvsplit($0, f)
  rc = f[col["company"]]; rt = f[col["title"]]; ru = f[col["url"]]
  status = tolower(f[col["status"]]); sub(/:.*/, "", status); status = trim(status)
  sameco = same_company(company, rc); sim = similar(title, rt)
  # a shared URL alone is not enough: some rows hold a search-results link shared by many jobs
  sameurl = myurl != "" && myurl == clean_url(ru) && (sameco || sim)
  clear(rcodes); codes(rt " " ru, rcodes); shared = 0
  for (k in MYC) if (k in rcodes) shared = 1
  dup = sameurl || (sameco && (sim || shared))
  line = f[col["date"]] " " status " | " rc " | " rt " | " ru
  if (dup && (status in COUNTED)) { out[++nout] = "DUPLICATE: " line; ndup++ }
  else if (dup && (status == "skipped" || status == "failed")) out[++nout] = "EARLIER: " line " | " substr(f[col["notes"]], 1, 120)
  else if (sameco) { nsame++; if (nsame <= 5) out[++nout] = "SAME COMPANY: " line }
}
END {
  if (nout == 0) print "none"
  for (i = 1; i <= nout; i++) print out[i]
  if (nsame > 5) print "SAME COMPANY: +" (nsame - 5) " more"
  exit (ndup > 0)
}' "$data/applications.csv"
