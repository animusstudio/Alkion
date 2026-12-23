import unittest

import verify_android_libraries as libraries

GRADLE = '''
devReleaseRuntimeClasspath - Runtime classpath of '/devRelease'.
+--- io.flutter:arm64_v8a_release:1.0.0-abc
+--- project :some_plugin
|    +--- androidx.core:core:1.3.0 -> 1.17.0
|    |    \\--- androidx.core:core-ktx:1.17.0 (*)
\\--- com.example:tool:1.0
'''
LISTED = '''# Libraries

- androidx.core
- com.example:tool
- com.android.tools:desugar_jdk_libs
'''


class VerifyAndroidLibrariesTest(unittest.TestCase):
    def test_accepts_groups_and_single_libraries(self):
        self.assertEqual(libraries.verify(GRADLE, LISTED), 4)

    def test_rejects_an_unlisted_library(self):
        with self.assertRaisesRegex(ValueError, 'not on the licenses page: com.example:new'):
            libraries.verify(GRADLE + '+--- com.example:new:2.0\n', LISTED)

    def test_reads_a_library_without_an_asked_version(self):
        with self.assertRaisesRegex(ValueError, 'page: com.example:new$'):
            libraries.verify(GRADLE + '+--- com.example:new -> 2.0\n', LISTED)

    def test_reads_the_library_taken_instead(self):
        with self.assertRaisesRegex(ValueError, 'page: com.other:lib$'):
            libraries.verify(GRADLE + '+--- com.example:old:1.0 -> com.other:lib:2.0\n', LISTED)

    def test_rejects_a_library_that_is_gone(self):
        with self.assertRaisesRegex(ValueError, 'no longer in the app: com.gone:lib'):
            libraries.verify(GRADLE, LISTED + '- com.gone:lib\n')

    def test_rejects_empty_gradle_output(self):
        with self.assertRaisesRegex(ValueError, 'no libraries'):
            libraries.verify('', LISTED)


if __name__ == '__main__':
    unittest.main()
