#!/bin/bash
# Run: bash build-glossary-template.sh <terms.tsv> <people.tsv> <out.md>  -> arm c template: base template + error-profile.md + terms + people. All three paths are outside the repo (work folder).
set -e
here="$(cd "$(dirname "$0")" && pwd)"
terms="$1"; people="$2"; out="$3"
[ -f "$terms" ] && [ -f "$people" ] && [ -n "$out" ] || { echo "usage: bash build-glossary-template.sh <terms.tsv> <people.tsv> <out.md>"; exit 1; }
{
  sed '/^Do NOT include the full transcript/,$d' "$here/notes-template-th.md"
  echo "## What this transcriber typically gets wrong"
  cat "$here/error-profile.md"
  echo
  echo "## Team terms (correct spelling ← forms seen or expected; * = guessed sound-alike)"
  awk -F'\t' 'NR>1 {a=$2; gsub(/\|/, ", ", a); w=$3; gsub(/\|/, ", ", w); s=$1; if (a!="") s=s" ← "a; if (w!="") s=s", wrong: "w; print "- " s}' "$terms"
  echo
  echo "## People (nickname ← other spellings; wrong = misheard forms seen). Use only these spellings for these people; a name not listed stays as heard and gets (?)."
  awk -F'\t' 'NR>1 {a=$2; gsub(/\|/, ", ", a); w=$3; gsub(/\|/, ", ", w); s=$1; if (a!="") s=s" ← "a; if (w!="") s=s"; wrong: "w; print "- " s}' "$people"
  echo
  echo "Do NOT include the full transcript in the output."
  echo
  echo "---"
  echo "Transcript:"
} > "$out"
echo "$out: $(wc -l < "$out") lines"
