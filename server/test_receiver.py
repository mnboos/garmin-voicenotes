import hashlib
import http.client
import json
from pathlib import Path
from smtplib import SMTPServerDisconnected
import tempfile
import threading
import unittest
from unittest.mock import Mock, patch

from mail_delivery import MailDelivery
from receiver import EmailQueue, Receiver, Repository


class ReceiverTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.server = Receiver(("127.0.0.1", 0), self.root, "test-token")
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.audio = b"RIFF" + (44).to_bytes(4, "little") + b"WAVE" + bytes(range(40))

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()
        self.temp.cleanup()

    def request(self, method, path, body, token="test-token"):
        client = http.client.HTTPConnection(*self.server.server_address)
        client.request(method, path, body, {"Authorization": "Bearer " + token})
        response = client.getresponse()
        result = response.status, json.loads(response.read())
        client.close()
        return result

    def put(self, index, content):
        return self.request("PUT", f"/api/notes/watch-123/chunks/{index}", content)[0]

    def finish(self, **changes):
        meta = dict(id="watch-123", chunks=2, bytes=len(self.audio), extension="wav")
        meta.update(changes)
        return self.request("POST", "/api/notes/watch-123/complete", json.dumps(meta))[0]

    def test_retry_after_disconnect_preserves_exact_audio(self):
        self.assertEqual(self.put(0, self.audio[:20]), 200)
        self.assertEqual(self.finish(), 409)
        # A restarted watch sends the first chunk again.
        self.assertEqual(self.put(0, self.audio[:20]), 200)
        self.assertEqual(self.put(1, self.audio[20:]), 200)
        self.assertEqual(self.finish(), 200)
        self.assertEqual(self.finish(), 200)
        self.assertEqual((self.root / "watch-123/note.wav").read_bytes(), self.audio)
        meta = json.loads((self.root / "watch-123/metadata.json").read_text())
        self.assertEqual(meta["sha256"], hashlib.sha256(self.audio).hexdigest())

    def test_rejects_conflicting_retry(self):
        self.assertEqual(self.put(0, self.audio), 200)
        self.assertEqual(self.put(0, b"different"), 409)

    def test_resync_restores_deleted_export(self):
        self.assertEqual(self.put(0, self.audio[:20]), 200)
        self.assertEqual(self.put(1, self.audio[20:]), 200)
        self.assertEqual(self.finish(), 200)
        exported = self.root / "watch-123/note.wav"
        exported.unlink()

        self.assertEqual(self.put(0, self.audio[:20]), 200)
        self.assertEqual(self.put(1, self.audio[20:]), 200)
        self.assertEqual(self.finish(), 200)
        self.assertEqual(exported.read_bytes(), self.audio)

    def test_archive_retry_keeps_local_audio_and_restores_network_copy(self):
        archive = self.root / "nas"
        data = self.root / "data"
        self.server.repository = Repository(data, archive)
        self.assertEqual(self.put(0, self.audio[:20]), 200)
        self.assertEqual(self.put(1, self.audio[20:]), 200)
        with self.assertLogs("voicenotes", level="ERROR"):
            self.assertEqual(self.finish(), 503)
        self.assertFalse(archive.exists())
        self.assertEqual((data / "watch-123/note.wav").read_bytes(), self.audio)
        archive.mkdir()
        self.assertEqual(self.finish(), 200)
        exported = archive / "watch-123.wav"
        self.assertEqual(exported.read_bytes(), self.audio)
        exported.unlink()
        self.assertEqual(self.finish(), 200)
        self.assertEqual(exported.read_bytes(), self.audio)
        self.assertEqual(list(archive.iterdir()), [exported])

    def test_email_queue_retries_after_restart_without_resending_completed_email(self):
        self.server.repository = Repository(self.root, email_enabled=True)
        self.assertEqual(self.put(0, self.audio[:20]), 200)
        self.assertEqual(self.put(1, self.audio[20:]), 200)
        self.assertEqual(self.finish(email="sent"), 200)
        self.assertEqual(self.finish(), 200)
        metadata = self.root / "watch-123/metadata.json"
        self.assertEqual(json.loads(metadata.read_text())["email"], "pending")

        delivery = Mock()
        delivery.send.side_effect = SMTPServerDisconnected
        with self.assertLogs("voicenotes", level="WARNING"):
            EmailQueue(self.server.repository, delivery).deliver_pending()
        self.assertEqual(json.loads(metadata.read_text())["email"], "pending")

        self.server.repository = Repository(self.root, email_enabled=True)
        delivery.reset_mock(side_effect=True)
        EmailQueue(self.server.repository, delivery).deliver_pending()
        delivery.send.assert_called_once_with("watch-123", "wav", hashlib.sha256(self.audio).hexdigest(), self.audio)
        self.assertEqual(self.finish(), 200)
        EmailQueue(self.server.repository, delivery).deliver_pending()
        self.assertEqual(delivery.send.call_count, 1)
        self.assertEqual(json.loads(metadata.read_text())["email"], "sent")

    def test_receiver_restart_retains_acknowledged_chunks(self):
        self.put(0, self.audio[:20])
        self.server.repository = Repository(self.root)
        self.assertEqual(self.put(1, self.audio[20:]), 200)
        self.assertEqual(self.finish(), 200)
        self.server.repository = Repository(self.root)
        self.assertEqual(self.put(0, self.audio[:20]), 200)
        self.assertEqual(self.finish(), 200)

    def test_auth_and_path_validation(self):
        self.assertEqual(self.request("PUT", "/api/notes/x/chunks/0", b"x", token="wrong")[0], 401)
        self.assertEqual(self.request("PUT", "/api/notes/../chunks/0", b"x")[0], 404)

    def test_rejects_oversize_and_bad_metadata(self):
        self.assertEqual(self.put(0, b"x" * 4097), 400)
        self.assertEqual(self.finish(chunks=-1), 400)
        self.assertEqual(self.finish(extension="exe"), 400)

    def test_accepts_large_recording_and_chunk_indexes(self):
        import wave

        archive = self.root / "nas"
        archive.mkdir()
        self.server.repository = Repository(self.root / "data", archive, email_enabled=True)
        folder = self.server.repository.root / "watch-123"
        folder.mkdir()
        recording = self.root / "stereo.wav"
        with wave.open(str(recording), "wb") as audio:
            audio.setparams((2, 2, 8_000, 0, "NONE", ""))
            for _ in range(30 * 60):
                audio.writeframesraw(bytes(32_000))

        with recording.open("rb") as audio:
            for index in range(10_000):
                (folder / f"{index:04d}.chunk").write_bytes(audio.read(4096))
            self.assertEqual(self.put(10_000, audio.read(4096)), 200)
            count = 10_001
            while block := audio.read(4096):
                (folder / f"{count:04d}.chunk").write_bytes(block)
                count += 1

        size = recording.stat().st_size
        self.assertEqual(self.finish(chunks=count, bytes=size), 200)
        with recording.open("rb") as audio:
            digest = hashlib.file_digest(audio, "sha256").hexdigest()
        for copy in (folder / "note.wav", archive / "watch-123.wav"):
            with copy.open("rb") as audio:
                self.assertEqual(hashlib.file_digest(audio, "sha256").hexdigest(), digest)
        delivery = Mock()
        EmailQueue(self.server.repository, delivery).deliver_pending()
        note_id, extension, checksum, attachment = delivery.send.call_args.args
        self.assertEqual((note_id, extension, checksum), ("watch-123", "wav", digest))
        self.assertEqual(hashlib.sha256(attachment).hexdigest(), digest)

    def test_never_finalizes_wrong_size_or_container(self):
        self.put(0, b"invalid")
        self.put(1, b"audio")
        self.assertEqual(self.finish(bytes=12), 422)
        self.assertEqual(self.finish(bytes=999), 409)
        self.assertFalse((self.root / "watch-123/metadata.json").exists())

    def test_finalization_respects_disk_quota_and_can_retry(self):
        self.assertEqual(self.put(0, self.audio[:20]), 200)
        self.assertEqual(self.put(1, self.audio[20:]), 200)
        with patch("receiver.MAX_DISK_BYTES", 2 * len(self.audio)):
            self.assertEqual(self.finish(), 507)
        folder = self.root / "watch-123"
        self.assertFalse((folder / "note.wav").exists())
        self.assertFalse((folder / "metadata.json").exists())
        self.assertEqual(self.finish(), 200)


class MailDeliveryTests(unittest.TestCase):
    @patch("mail_delivery.smtplib.SMTP")
    def test_mail_uses_tls_and_preserves_attachment(self, smtp):
        config = {
            "VOICENOTES_SMTP_HOST": "smtp.example.test",
            "VOICENOTES_EMAIL_FROM": "watch@example.test",
            "VOICENOTES_EMAIL_TO": "inbox@example.test",
            "VOICENOTES_SMTP_USER": "watch",
            "VOICENOTES_SMTP_PASSWORD": "test-password",
        }
        delivery = MailDelivery.from_environment(config)
        delivery.send("watch-123", "ogg", "digest", b"OggSoriginal-audio")
        smtp.assert_called_once_with("smtp.example.test", 587, timeout=15)
        client = smtp.return_value
        self.assertEqual([call[0] for call in client.method_calls], ["starttls", "login", "send_message", "close"])
        message = client.send_message.call_args.args[0]
        attachment, = message.iter_attachments()
        self.assertEqual(attachment.get_filename(), "watch-123.ogg")
        self.assertEqual(attachment.get_payload(decode=True), b"OggSoriginal-audio")
        self.assertEqual(client.send_message.call_args.kwargs["to_addrs"], ["inbox@example.test"])


if __name__ == "__main__":
    unittest.main()
