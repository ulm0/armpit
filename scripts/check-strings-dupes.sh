#!/bin/sh
# Fails when a Localizable.strings table defines a key twice (the later value silently wins).
# LC_ALL=C: locale collation makes uniq treat "More" and "more" as duplicates.
cd "$(dirname "$0")/.." || exit 1
status=0
for f in Resources/*.lproj/*.strings; do
  d=$(LC_ALL=C grep -o '^"[^"]*" *=' "$f" | LC_ALL=C sort | LC_ALL=C uniq -d)
  if [ -n "$d" ]; then echo "$f: duplicate keys:"; echo "$d"; status=1; fi
done
exit $status
