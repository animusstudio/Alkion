#!/usr/bin/env python3
"""Check that the licenses page lists every Android library of the app.

Reads `gradlew :app:dependencies` for one runtime classpath on standard input
and compares it with the "- group" and "- group:name" lines of
assets/licenses/android-libraries.md. A group line covers all its libraries.
Flutter's own engine is on the page's list of Flutter packages.
"""
from pathlib import Path
import re
import sys

LIST = Path(__file__).resolve().parents[1] / 'assets/licenses/android-libraries.md'
# Android Gradle adds this one outside the runtime classpath.
DESUGAR = 'com.android.tools:desugar_jdk_libs'
# A library, and after an arrow the other library that Gradle took instead.
MODULE = re.compile(r'--- ([\w.-]+:[\w.-]+)(?:.*-> ([\w.-]+:[\w.-]+):)?')
ENTRY = re.compile(r'^- ([\w.-]+(?::[\w.-]+)?)$', re.MULTILINE)


def verify(dependencies, listed):
    """Raise ValueError unless both texts name the same libraries."""
    modules = {taken or asked for asked, taken in MODULE.findall(dependencies)}
    modules = {name for name in modules if not name.startswith('io.flutter:')}
    if not modules:
        raise ValueError('no libraries in the Gradle output')
    modules.add(DESUGAR)
    entries = set(ENTRY.findall(listed))
    used = {entry for name in modules for entry in (name, name.split(':')[0])}
    missing = sorted(name for name in modules
                     if name not in entries and name.split(':')[0] not in entries)
    if missing:
        raise ValueError('not on the licenses page: ' + ', '.join(missing))
    if stale := sorted(entries - used):
        raise ValueError('listed but no longer in the app: ' + ', '.join(stale))
    return len(modules)


if __name__ == '__main__':
    try:
        count = verify(sys.stdin.read(), LIST.read_text())
    except ValueError as error:
        sys.exit(f'Android libraries: {error}')
    print(f'Android libraries: {count} listed')
