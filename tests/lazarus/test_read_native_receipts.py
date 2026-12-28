import csv
import json
from pathlib import Path
import tempfile
import unittest

from read_native_receipts import digest, read_receipt


class NativeReceiptTests(unittest.TestCase):
    def test_pinned_receipt_and_tampering(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'receipt.json'
            row = [''] * 48
            row[:10] = ['run', 'candidate', '1', '1', 'stream', 'stream', 'diagnostics', '1', '0', '0']
            row[10], row[14], row[46] = '10', '0', '1'
            with path.with_suffix('.csv').open('w', newline='') as stream:
                csv.writer(stream).writerow(row)
            path.with_suffix('.log').write_text('DONE\n')
            meta = dict(run='run', variant='candidate', round=1, set='live-py-0', status='complete',
                        csv=digest(path.with_suffix('.csv')), log=digest(path.with_suffix('.log')))
            path.write_text(json.dumps(meta))
            rows = read_receipt(path)
            self.assertEqual(rows[0]['status'], 'unverified')
            self.assertEqual(rows[0]['contention'], 'unknown')
            path.with_suffix('.csv').write_text('tampered')
            with self.assertRaises(ValueError):
                read_receipt(path)


if __name__ == '__main__':
    unittest.main()
