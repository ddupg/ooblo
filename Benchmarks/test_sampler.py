import ctypes
import os
from pathlib import Path
import tempfile
import time
import unittest

from run import Sample, load_probe


class SamplerTest(unittest.TestCase):
    def test_cpu_counter_uses_nanoseconds(self):
        with tempfile.TemporaryDirectory() as directory:
            probe = load_probe(Path(directory))
            start = Sample()
            end = Sample()
            pid = os.getpid()

            self.assertEqual(probe(pid, ctypes.byref(start)), 0)
            reference_start = time.process_time_ns()
            while time.process_time_ns() - reference_start < 100_000_000:
                pass
            reference_delta = time.process_time_ns() - reference_start
            self.assertEqual(probe(pid, ctypes.byref(end)), 0)

            self.assertAlmostEqual(end.cpu_ns - start.cpu_ns, reference_delta, delta=5_000_000)


if __name__ == "__main__":
    unittest.main()
