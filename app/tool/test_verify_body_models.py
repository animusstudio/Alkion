import hashlib
import json
import unittest

import verify_body_models as models


def digest(content):
    return hashlib.sha256(content).hexdigest()


class VerifyBodyModelsTest(unittest.TestCase):
    def setUp(self):
        binary = b'synthetic mesh only'
        self.content = {
            'figure/body.mesh.bin': binary,
            'figure/body.mesh.json': json.dumps({'sha256': digest(binary)}).encode(),
            'figure/regions.png': b'synthetic mask only',
        }
        self.extra = ['NOTICE.md']
        self.files = {name: digest(value) for name, value in self.content.items()}

    def check(self):
        models.verify(self.content.__getitem__, [*self.content, *self.extra], self.files)

    def test_accepts_the_approved_bytes(self):
        self.check()

    def test_rejects_changed_bytes(self):
        self.content['figure/regions.png'] = b'changed'
        with self.assertRaisesRegex(ValueError, 'not the approved bytes'):
            self.check()

    def test_rejects_a_missing_file(self):
        del self.content['figure/body.mesh.bin']
        with self.assertRaisesRegex(ValueError, 'missing'):
            self.check()

    def test_rejects_any_other_file(self):
        self.extra.append('female/body.mesh.bin')
        with self.assertRaisesRegex(ValueError, 'female/body.mesh.bin: not an approved file'):
            self.check()

    def test_rejects_a_missing_notice(self):
        self.extra.clear()
        with self.assertRaisesRegex(ValueError, 'NOTICE.md: missing'):
            self.check()

    def test_rejects_a_manifest_of_another_binary(self):
        other = json.dumps({'sha256': digest(b'another mesh')}).encode()
        self.content['figure/body.mesh.json'] = other
        self.files['figure/body.mesh.json'] = digest(other)
        with self.assertRaisesRegex(ValueError, 'does not describe'):
            self.check()


if __name__ == '__main__':
    unittest.main()
