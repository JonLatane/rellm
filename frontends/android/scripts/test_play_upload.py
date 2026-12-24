"""Retry behavior of play_upload.py, against a fake Play API.  python3 -m unittest discover -s scripts -p 'test_play_upload.py'"""
import argparse
import contextlib
import http.client
import io
import tempfile
import unittest
import urllib.error
from unittest import mock

import play_upload


class FakePlay:
    """Stands in for `play_upload.call`: `failures` maps a step to the HTTP statuses its next calls fail with."""

    def __init__(self, failures, commit_applies=False):
        self.failures = failures
        self.commit_applies = commit_applies  # a failing commit goes through all the same
        self.released = []
        self.steps = []

    def __call__(self, method, url, what, headers, body=None, timeout=120):
        if url.endswith(":commit"):
            step = "commit"
        elif "/bundles" in url:
            step = "bundle"
        elif "/tracks/" in url:
            step = "read" if method == "GET" else "assign"
        else:
            step = "edit"
        self.steps.append(step)
        status = self.failures.get(step, []).pop(0) if self.failures.get(step) else None
        if step == "commit" and (status is None or self.commit_applies):
            self.released = ["7"]
        if status is not None:
            raise play_upload.PlayError(what, "nope", status)
        return {"id": "e", "versionCode": 7, "releases": [{"versionCodes": self.released}]}


class RetryTests(unittest.TestCase):
    def publish(self, fake):
        with tempfile.NamedTemporaryFile() as bundle, mock.patch.object(play_upload, "call", fake), \
                mock.patch.object(play_upload.time, "sleep") as sleep, contextlib.redirect_stdout(io.StringIO()):
            args = argparse.Namespace(package="a.b", bundle=bundle.name, track="internal", mapping=None)
            self.sleeps = sleep.call_args_list
            return play_upload.publish_with_retries(args, {}, "completed", [])

    def test_unavailable_is_tried_again_after_a_delay(self):
        fake = FakePlay({"assign": [503]})
        self.assertEqual(self.publish(fake), 7)
        self.assertEqual(fake.steps.count("bundle"), 2)
        self.assertEqual(self.sleeps, [mock.call(30)])

    def test_a_refusal_is_not_tried_again(self):
        fake = FakePlay({"assign": [400]})
        with self.assertRaises(play_upload.PlayError):
            self.publish(fake)
        self.assertEqual(fake.steps.count("bundle"), 1)

    def test_it_gives_up_in_the_end(self):
        fake = FakePlay({"assign": [503] * 10})
        with self.assertRaises(play_upload.PlayError):
            self.publish(fake)
        self.assertEqual(fake.steps.count("bundle"), len(play_upload.RETRY_DELAYS) + 1)

    def test_a_commit_that_went_through_is_not_uploaded_again(self):
        fake = FakePlay({"commit": [503]}, commit_applies=True)
        self.assertEqual(self.publish(fake), 7)
        self.assertEqual(fake.steps.count("bundle"), 1)

    def test_a_commit_that_did_not_go_through_is_uploaded_again(self):
        fake = FakePlay({"commit": [503]})
        self.assertEqual(self.publish(fake), 7)
        self.assertEqual(fake.steps.count("bundle"), 2)


class CallTests(unittest.TestCase):
    def test_a_connection_dropped_in_an_error_body_is_still_temporary(self):
        class Dropped(io.BytesIO):
            def read(self, *args):
                raise http.client.IncompleteRead(b"")

        error = urllib.error.HTTPError("https://play", 503, "Unavailable", {}, Dropped())
        with mock.patch.object(play_upload.urllib.request, "urlopen", side_effect=error):
            with self.assertRaises(play_upload.PlayError) as raised:
                play_upload.call("GET", "https://play", "Reading", {})
        self.assertTrue(raised.exception.transient)


if __name__ == "__main__":
    unittest.main()
