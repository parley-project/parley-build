#!/usr/bin/env bash
#
# Run the test suite of every Parley / fsh module, in dependency order, and print one table.
#
#   run-all-tests.sh                     all modules: mvn clean install, tests included
#   run-all-tests.sh -r /path/to/git     the folder that holds the module folders (default: the folder holding parley-build)
#   run-all-tests.sh -s                  smoke set only: tests tagged "smoke"
#   run-all-tests.sh -f parley-files     start at that module (to carry on after fixing one)
#   run-all-tests.sh -o parley-core,parley-io    only these, in dependency order
#                                        (a folder name also matches the modules inside it)
#   run-all-tests.sh -t                  "mvn clean test" instead of "clean install" (see the note below)
#   run-all-tests.sh -- -DargLine=...    anything after -- goes to mvn
#
# Each module's full output is in LOGDIR/<module>.log (default: test-logs beside the modules; FOLDER_MODULE.log for
# FOLDER/MODULE). The exit status is the number of modules that did not pass, so it can gate a
# release script.
#
# Note: the modules depend on one another's SNAPSHOT jars, so the default is "install": a module
# is built and tested with the ones installed just before it. -t tests against whatever is already
# in ~/.m2 and is only right when everything there is current.
#
# Needs: bash, mvn and a JDK on PATH. No Windows, no GNU tools: plain macOS and Linux utilities.

# dependency order: a module comes after everything it depends on (parley-bom is last).
# FOLDER/MODULE is a module inside a folder, built on its own: parley-files-viewer-tui's browser
# comes before fsh (fsh builds it in) and its Lanterna plugin after (it uses fsh).
ALL_MODULES="parley-parent swing-widgets parley-launcher parley-brand parley-core parley-json-api parley-json parley-logging \
parley-io parley-term parley-iam parley-files parley-net parley-dns parley-ftp parley-ssh \
parley-mail parley-pop3 parley-imap parley-smtp parley-files-ftp parley-files-sftp \
parley-files-sftp-jsch parley-files-sftp-mina parley-files-sftp-parley-ssh parley-files-jdbc \
parley-credentials-keychain parley-files-swing parley-simple-chart parley-dap \
parley-files-viewer-tui/parley-files-viewer-tui parley-files-archive parley-files-vfs \
parley-files-viewer-web parley-files-webdav parley-fsh \
parley-files-viewer-tui/parley-files-viewer-tui-lanterna parley-fsh-debug parley-fsh-dap \
parley-fsh-studio parley-fshdb parley-fsh-scribe parley-fsh-vi parley-sql parley-fsh-web parley-irc \
parley-jdbc-schema parley-iam-registry-jdbc parley-iam-registry-caching parley-mail-web \
parley-mqtt parley-nfs parley-files-nfs parley-files-viewer parley-server-admin parley-bom"

ROOT=$(cd "$(dirname "$0")/.." && pwd)
FROM=""
ONLY=""
GOAL="clean install"
LOGDIR=""
SMOKE=0
EXTRA=""

while [ $# -gt 0 ]; do
  case "$1" in
    -r) ROOT=$(cd "$2" && pwd) || exit 2; shift 2 ;;
    -f) FROM="$2"; shift 2 ;;
    -o) ONLY=$(echo "$2" | tr ',' ' '); shift 2 ;;
    -t) GOAL="clean test"; shift ;;
    -s) SMOKE=1; shift ;;
    -l) LOGDIR="$2"; shift 2 ;;
    --) shift; EXTRA="$*"; break ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (try -h)" >&2; exit 2 ;;
  esac
done

LOGDIR=${LOGDIR:-$ROOT/test-logs}
mkdir -p "$LOGDIR" || exit 2

# a smoke run takes only the tagged tests; coverage checks cannot pass on so few, so they are off
if [ $SMOKE -eq 1 ]; then
  EXTRA="-Dgroups=smoke -Djacoco.skip=true $EXTRA"
fi

# the modules to run, in order
RUN=""
started=0
[ -z "$FROM" ] && started=1
for m in $ALL_MODULES; do
  case "$m" in "$FROM"|"$FROM"/*) started=1 ;; esac
  [ $started -eq 1 ] || continue
  if [ -n "$ONLY" ]; then
    case " $ONLY " in *" $m "*|*" ${m%%/*} "*) ;; *) continue ;; esac
  fi
  RUN="$RUN $m"
done
if [ -z "$RUN" ]; then
  echo "no module to run (check -f / -o)" >&2
  exit 2
fi

# the value of an attribute (tests, failures, errors, skipped) on a report's <testsuite ...> element
attr() {
  # $1 file, $2 attribute name
  tr '\n' ' ' < "$1" | grep -o '<testsuite [^>]*>' | head -1 | grep -o " $2=\"[0-9]*\"" | head -1 | grep -o '[0-9]*'
}

echo "== $(date)"
echo "== mvn:  $(mvn -v 2>/dev/null | head -1)"
echo "== java: $(java -version 2>&1 | head -1)"
echo "== root: $ROOT   goal: mvn -B -ntp -Dmaven.test.failure.ignore=true $GOAL $EXTRA"
echo

ROWS=""
FAILED=0
TT=0; TF=0; TE=0; TS=0
TOTAL_START=$(date +%s)

for m in $RUN; do
  dir="$ROOT/$m"
  if [ ! -d "$dir" ]; then
    ROWS="$ROWS$(printf '%-56s %7s %5s %5s %5s %6s  %s' "$m" "-" "-" "-" "-" "-" "MISSING")
"
    FAILED=$((FAILED+1))
    continue
  fi
  printf '%-56s ... ' "$m"
  start=$(date +%s)
  # (test failures do not stop the build, so every module is built and its report written)
  ( cd "$dir" && mvn -B -ntp -Dmaven.test.failure.ignore=true $GOAL $EXTRA ) > "$LOGDIR/$(echo "$m" | tr / _).log" 2>&1
  rc=$?
  secs=$(( $(date +%s) - start ))

  tests=0; fails=0; errs=0; skips=0; reports=0
  # (a folder that builds several modules, like parley-launcher, has a report folder in each)
  for f in "$dir"/target/surefire-reports/TEST-*.xml "$dir"/*/target/surefire-reports/TEST-*.xml; do
    [ -f "$f" ] || continue
    reports=$((reports+1))
    t=$(attr "$f" tests);    tests=$((tests + ${t:-0}))
    x=$(attr "$f" failures); fails=$((fails + ${x:-0}))
    e=$(attr "$f" errors);   errs=$((errs + ${e:-0}))
    s=$(attr "$f" skipped);  skips=$((skips + ${s:-0}))
  done

  # files the run left behind in the module's folder (a clean run leaves none)
  dirty=$(git -C "$dir" status --porcelain 2>/dev/null | wc -l | tr -d ' ')

  if [ $rc -ne 0 ]; then
    status="BUILD FAILED"
  elif [ $SMOKE -eq 1 ] && [ $tests -eq 0 ]; then
    status="ok"
  elif [ $reports -eq 0 ] && [ "$m" != "parley-parent" ] && [ "$m" != "parley-bom" ]; then
    status="NO TESTS RAN"
  elif [ $((fails + errs)) -gt 0 ]; then
    status="FAIL"
  else
    status="ok"
  fi
  [ "$status" = "ok" ] || FAILED=$((FAILED+1))
  [ "$dirty" -gt 0 ] && status="$status (+$dirty untracked/changed)"

  TT=$((TT+tests)); TF=$((TF+fails)); TE=$((TE+errs)); TS=$((TS+skips))
  row=$(printf '%-56s %7d %5d %5d %5d %5ds  %s' "$m" "$tests" "$fails" "$errs" "$skips" "$secs" "$status")
  ROWS="$ROWS$row
"
  echo "$status ($secs s)"
done

TOTAL_SECS=$(( $(date +%s) - TOTAL_START ))
echo
printf '%-56s %7s %5s %5s %5s %6s  %s\n' "module" "tests" "fail" "err" "skip" "time" "result"
printf '%-56s %7s %5s %5s %5s %6s  %s\n' "--------------------------------------------------------" "-------" "-----" "-----" "-----" "------" "------"
printf '%s' "$ROWS"
printf '%-56s %7s %5s %5s %5s %6s  %s\n' "--------------------------------------------------------" "-------" "-----" "-----" "-----" "------" "------"
printf '%-56s %7d %5d %5d %5d %5ds\n' "TOTAL" "$TT" "$TF" "$TE" "$TS" "$TOTAL_SECS"
echo
if [ $FAILED -eq 0 ]; then
  echo "ALL MODULES PASSED   (logs: $LOGDIR)"
else
  echo "$FAILED MODULE(S) DID NOT PASS   (logs: $LOGDIR)"
  echo "  failing tests of a module:  grep -l -E '<(failure|error)' <module>/target/surefire-reports/*.xml"
fi
exit $FAILED

