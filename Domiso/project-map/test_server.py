import json
from pathlib import Path
import tempfile
import unittest

from server import sanitize, snapshot


class ObserverTests(unittest.TestCase):
    def test_string_flags_and_private_fields(self):
        result = sanitize({'version': '4.6.6', 'playback': {'playing': '0', 'paused': '1'},
                           'options': {'follow': '0'}, 'song': {'text': 'PRIVATE', 'path': 'secret/file.mid'},
                           'encryption': {'score': 'PRIVATE'}})
        self.assertFalse(result['playback']['playing'])
        self.assertTrue(result['playback']['paused'])
        self.assertFalse(result['options']['follow'])
        self.assertNotIn('PRIVATE', json.dumps(result))
        self.assertNotIn('secret/', json.dumps(result))

    def test_version_and_process_boundaries(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            product = root / 'Domiso'
            product.mkdir()
            bridges = root / 'bridges'
            folder = bridges / '100_200'
            folder.mkdir(parents=True)
            (folder / 'host-ready.json').write_text(json.dumps({'pid': 101, 'test': False}))
            state = {'version': '4.6.5', 'playback': {}, 'options': {}}
            state_file = folder / 'state.json'
            state_file.write_text(json.dumps(state))
            probe = lambda pid: {100: product / 'Domiso.exe', 101: product / 'ui_runtime' / 'DomisoWebHost.exe'}.get(pid)
            read = lambda: snapshot(bridges, product, probe, '4.6.6')
            self.assertFalse(read()['connected'])
            self.assertEqual(read()['otherVersions'], ['4.6.5'])
            state['version'] = '4.6.6'
            state_file.write_text(json.dumps(state))
            self.assertTrue(read()['connected'])
            self.assertFalse(snapshot(bridges, product, lambda pid: None, '4.6.6')['connected'])
            (folder / 'host-ready.json').write_text(json.dumps({'pid': 101, 'test': True}))
            self.assertFalse(read()['connected'])
            (folder / 'host-ready.json').write_text(json.dumps({'pid': 101, 'test': False}))
            state_file.write_text('{partial')
            self.assertFalse(read()['connected'])


if __name__ == '__main__':
    unittest.main()
