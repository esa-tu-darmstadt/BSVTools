"""Regression tests for cleaning a generated project (requires GNU make and bsc)."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


TOOLS = Path(__file__).resolve().parents[1]


@unittest.skipUnless(all(shutil.which(tool) for tool in ('make', 'bsc', 'cc', 'c++')),
                     'requires make, bsc and a C/C++ compiler')
class CleanTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.project = Path(self.temp.name)
        self.run_command(sys.executable, str(TOOLS / 'bsvNew.py'), 'Example')

    def run_command(self, *command):
        return subprocess.run(command, cwd=self.project, check=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)

    def test_clean_removes_only_generated_foreign_objects(self):
        src = self.project / 'src'
        build = self.project / 'custom-build'
        library = self.project / 'libraries' / 'Example'
        library.mkdir()
        c_source = library / 'helper.c'
        cpp_source = src / 'helper.cpp'
        cc_source = src / 'other.cc'
        cxx_source = src / 'extra.cxx'
        for i, source in enumerate((c_source, cpp_source, cc_source, cxx_source)):
            source.write_text('int helper_%d(void) { return %d; }\n' % (i, i))
        prebuilt_source = library / 'prebuilt.c'
        prebuilt_source.write_text('int prebuilt(void) { return 1; }\n')
        prebuilt = prebuilt_source.with_suffix('.o')
        self.run_command('cc', '-c', str(prebuilt_source), '-o', str(prebuilt))
        unrelated = src / 'unrelated.o'
        unrelated.write_bytes(b'not a generated object')

        # The linker runs in BUILDDIR, not the project root. Exercise both
        # absolute library paths and relative user paths, and a prebuilt object.
        args = ('BUILDDIR=custom-build', 'C_FILES=%s %s' % (c_source, prebuilt),
                'CPP_FILES=../src/helper.cpp ../src/other.cc ../src/extra.cxx')
        result = self.run_command('make', 'sim', *args)
        self.assertIn('Hello World', result.stdout)
        objects = [p.with_suffix('.o') for p in (c_source, cpp_source, cc_source, cxx_source)]
        for obj in objects:
            self.assertTrue(obj.is_file(), 'simulation did not generate %s' % obj)

        self.run_command('make', 'clean', *args)
        for obj in objects:
            self.assertFalse(obj.exists(), 'clean left %s' % obj)
        for source in (c_source, cpp_source, cc_source, cxx_source, prebuilt_source):
            self.assertTrue(source.is_file())
        self.assertTrue(prebuilt.is_file())
        self.assertTrue(unrelated.is_file())
        self.assertTrue(build.is_dir())
        self.assertFalse((build / 'out').exists())
        # Cleaning a second time should also succeed.
        self.run_command('make', 'clean', *args)

    def test_clean_all_removes_foreign_objects_and_build_directory(self):
        src = self.project / 'src' / 'helper.c'
        src.write_text('int helper(void) { return 0; }\n')
        args = ('C_FILES=../src/helper.c',)
        self.run_command('make', 'sim', *args)
        self.assertTrue(src.with_suffix('.o').exists())
        self.run_command('make', 'clean_all', *args)
        self.assertFalse(src.with_suffix('.o').exists())
        self.assertFalse((self.project / 'build').exists())
        self.assertTrue(src.exists())

    def test_clean_without_foreign_files(self):
        self.run_command('make', 'sim')
        self.run_command('make', 'clean')
        self.assertFalse((self.project / 'build' / 'out').exists())


if __name__ == '__main__':
    unittest.main()
