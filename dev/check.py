"""Run from the repository root in the Granin development container."""

import fcntl
import json
import os
from collections import Counter, deque
from pathlib import Path
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET


def diagnostic(message):
    print(message, file=sys.stderr)


def run(command, log, **kwargs):
    with log.open("w") as stream:
        return subprocess.run(command, stdout=stream, stderr=subprocess.STDOUT,
                              **kwargs).returncode


def show_log(log):
    with log.open(errors="replace") as stream:
        for line in deque(stream, maxlen=20):
            diagnostic(line.rstrip()[:300])


def run_step(label, command, log):
    status = run(command, log)
    if status:
        diagnostic(f"{label} failed (exit {status}).")
        show_log(log)
    return status


def flutter_report(report):
    counts = Counter()
    names = {}
    errors = {}
    outcome = None
    with report.open() as stream:
        for line in stream:
            event = json.loads(line)
            match event["type"]:
                case "testStart":
                    test = event["test"]
                    names[test["id"]] = test["name"]
                case "error":
                    errors.setdefault(event["testID"], event["error"])
                case "testDone":
                    if event["hidden"]:
                        continue
                    if event["skipped"]:
                        counts["skipped"] += 1
                    elif event["result"] == "success":
                        counts["passed"] += 1
                    else:
                        counts["failed"] += 1
                        if counts["failed"] <= 3:
                            test_id = event["testID"]
                            diagnostic(names[test_id][:300])
                            for line in errors.get(test_id, "").splitlines()[:5]:
                                diagnostic(line[:300])
                case "done":
                    outcome = event["success"]
    if outcome is None:
        raise ValueError("the runner did not complete")
    return counts, outcome is True and not counts["failed"]


def android_report(reports):
    counts = Counter()
    shown_failures = 0
    for report in sorted(reports.glob("TEST-*.xml")):
        suite = ET.parse(report).getroot()
        if suite.tag != "testsuite":
            raise ValueError("unexpected Gradle report format")
        total = int(suite.attrib["tests"])
        failed = int(suite.attrib["failures"]) + int(suite.attrib["errors"])
        skipped = int(suite.attrib["skipped"])
        if failed < 0 or skipped < 0 or total < failed + skipped:
            raise ValueError("inconsistent Gradle test counts")
        counts.update(passed=total - failed - skipped, failed=failed, skipped=skipped)
        if failed and shown_failures < 3:
            for test in suite.findall("testcase"):
                failure = test.find("failure")
                if failure is None:
                    failure = test.find("error")
                if failure is not None:
                    diagnostic(f"{test.attrib['classname']} > {test.attrib['name']}"[:300])
                    for line in failure.get("message", "").splitlines()[:5]:
                        diagnostic(line[:300])
                    shown_failures += 1
                    if shown_failures == 3:
                        break
    return counts, not counts["failed"]


def test_step(label, command, log, read_report, **kwargs):
    status = run(command, log, **kwargs)
    failures_reported = False
    try:
        counts, success = read_report()
        if not sum(counts.values()):
            raise ValueError("no test results")
        summary = (f"{label}: {counts['passed']} passed, {counts['failed']} failed, "
                   f"{counts['skipped']} skipped")
    except (OSError, ValueError, KeyError, ET.ParseError) as error:
        diagnostic(f"{label}: {error}")
        success = False
    else:
        failures_reported = bool(counts["failed"])
        if not counts["passed"] and not counts["failed"]:
            diagnostic(f"{label}: all tests were skipped")
            success = False
        print(summary, file=sys.stdout if success and not status else sys.stderr, flush=True)

    if status or not success:
        diagnostic(f"{label} failed (exit {status or 1}).")
        if not failures_reported:
            show_log(log)
        return status or 1
    return 0


def main(work):
    log = work / "run.log"
    status = run_step("Flutter dependencies",
                      ["flutter", "pub", "get", "--offline", "--enforce-lockfile"], log)
    if status:
        return status

    analyze = run_step("Flutter analyze", ["flutter", "analyze", "--no-pub"], log)
    if not analyze:
        print("Flutter analyze: OK", flush=True)

    flutter_json = work / "flutter.json"
    flutter_tests = test_step(
        "Flutter tests",
        ["flutter", "test", "--no-pub", "--reporter", "silent",
         "--file-reporter", f"json:{flutter_json}"],
        log, lambda: flutter_report(flutter_json),
        env={**os.environ, "GRANIN_LIVE_DEEPSEEK": "0"},
    )

    configure = run_step("Android configuration",
                         ["flutter", "build", "apk", "--debug", "--config-only", "--no-pub"], log)
    if configure:
        return analyze or flutter_tests or configure

    # Collect XML in a fresh directory, even when Gradle's normal reports
    # already exist, and leave the project's regular test configuration intact.
    init_script = work / "check.gradle"
    init_script.write_text("""\
gradle.taskGraph.whenReady { graph ->
    def test = graph.allTasks.find { it.path == ':app:testDebugUnitTest' }
    if (test != null) {
        test.reports.junitXml.required.set(true)
        test.reports.junitXml.outputLocation.set(new File(System.getenv('GRANIN_CHECK_XML')))
    }
}
""")
    android_xml = work / "android"
    # The Android build script reads the release password during configuration
    # if present in the host home. Give the unit-test run an empty location.
    android_tests = test_step(
        "Android JVM tests",
        ["./gradlew", "--offline", "--console=plain", "--no-configuration-cache",
         "--init-script", str(init_script), ":app:testDebugUnitTest", "--rerun"],
        log, lambda: android_report(android_xml), cwd="android",
        env={**os.environ, "GRANIN_CHECK_XML": str(android_xml),
             "DISTROBOX_HOST_HOME": str(work)},
    )
    return analyze or flutter_tests or android_tests


if __name__ == "__main__":
    try:
        lock = os.open(".", os.O_RDONLY | os.O_DIRECTORY)
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            diagnostic("Granin check is already running in this checkout.")
            sys.exit(1)
        with tempfile.TemporaryDirectory(prefix="granin-check.") as work:
            status = main(Path(work))
        sys.exit(status if status >= 0 else 128 - status)
    except OSError as error:
        diagnostic(f"Granin check: {error}")
        sys.exit(1)
    except KeyboardInterrupt:
        sys.exit(130)
