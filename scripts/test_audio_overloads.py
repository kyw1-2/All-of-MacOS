#!/usr/bin/env python3
"""Sanitized examples of the two overload sources, never joined."""
import importlib.util
import json
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("audio_overloads", Path(__file__).with_name("audio-overloads.py"))
if spec is None or spec.loader is None:
    raise RuntimeError("Unable to load audio-overloads.py")
audio = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audio)
TIME = "2026-12-15 18:01:17.556843+0900"
LAUNCH = "f7c24d32-c7d2-4e0f-aa9d-7b6dbda69ed4"


class AudioOverloadTests(unittest.TestCase):
    def test_log_query_timeout_scales_to_a_finite_ceiling(self):
        self.assertEqual(audio.query_timeout(60), 31)
        self.assertEqual(audio.query_timeout(20 * 60), 35)
        self.assertEqual(audio.query_timeout(2 * 3600), 60)
        self.assertEqual(audio.query_timeout(24 * 3600), 180)

    def test_observed_analytics_shape_whitelists_fields_and_never_borrows_aom_context(self):
        report = {'processImagePath': '/usr/sbin/coreaudiod', 'subsystem': 'com.apple.audioanalytics',
                  'category': 'carc', 'timestamp': TIME, 'eventMessage':
                  'Sending message. { category=IO, type=error, message=["cause_set": 8, '
                  '"issue_type": overload, "io_buffer_size": 128, "output_device_transport_list": AirPlay, '
                  '"HAL_client_IO_duration": 31250, "safety_violation_sample_gap": 82, "sample_rate": 48000, '
                  '"HostApplicationDisplayID": com.example.sensitive, "input_device_uid_list": secretDevice<…> }'}
        row = audio.event_row(report)
        self.assertEqual((row['client'], row['transport'], row['clientIOUs'], row['safetyGapFrames']),
                         ('Other', 'AirPlay', 31.25, 82))
        self.assertEqual(row['timeBasis'], 'analytics-log')
        self.assertEqual(row['timestamp'], '2026-12-15T18:01:17.556843+09:00')
        for key in ('output', 'trackedAOMTaps', 'recentDefaultChangeMS', 'recentWakeMS'):
            self.assertIsNone(row[key])
        self.assertNotRegex(json.dumps(row), 'sensitive|secretDevice')
        self.assertIsNone(audio.event_row(dict(report, processImagePath='/usr/bin/unrelated')))
        forged = dict(report, processImagePath='/tmp/coreaudiod')
        self.assertIsNone(audio.event_row(forged, aom_executable='/tmp/coreaudiod'))
        self.assertIsNone(audio.analytics_message(forged))
        self.assertIsNone(audio.event_row(dict(report, timestamp='a timestamp')))
        self.assertEqual(audio.timestamp('2026-12-15T09:01:17.556Z'), '2026-12-15T09:01:17.556000+00:00')

    def test_grouped_lost_context_is_not_enriched_into_an_individual_notice(self):
        payload = dict(evidence='aom-hal-notice', scope='privateAggregate', timestamp=TIME,
                       status='notice', count=1, output='out-00000000cafebabe', transport='AirPlay',
                       identityEvidence='listener-object-validated-at-drain', trackedAOMTaps=0,
                       ioBufferFrames=128, bufferEvidence='last-aggregate-callback',
                       recentDefaultChangeMS=13, recentWakeMS=5001, appID='private.app',
                       streamSession=2, launch=LAUNCH)
        log = dict(processImagePath='/Applications/All of MacOS.app/Contents/MacOS/AllOfMacOS',
                   subsystem='com.kyw.allofmacos', category='audio-overload')

        def row(**changes):
            return audio.event_row(dict(log, eventMessage=audio.APP_PREFIX + json.dumps(dict(payload, **changes))))

        parsed = row()
        self.assertEqual(parsed['timeBasis'], 'notice-delivery')
        self.assertEqual(parsed['trackedAOMTaps'], 0)
        self.assertEqual(parsed['output'], payload['output'])
        self.assertEqual(parsed['ioBufferFrames'], 128)
        self.assertEqual((parsed['launch'], parsed['streamSession']), (LAUNCH, 2))
        self.assertIsNone(row(launch=None)['streamSession'])
        self.assertIsNone(parsed['recentWakeMS'])
        self.assertNotIn('appID', parsed)
        self.assertIsNone(row(count=2))
        self.assertIsNone(row(count=True))
        self.assertIsNone(row(identityEvidence=None)['output'])
        self.assertIsNone(row(output='raw-uid')['output'])
        lost = row(status='lost-context', count=7)
        self.assertEqual((lost['count'], lost['timeBasis']), (7, 'drain'))
        for key in ('output', 'transport', 'trackedAOMTaps', 'ioBufferFrames', 'recentDefaultChangeMS'):
            self.assertIsNone(lost[key])

        forged = dict(log, processImagePath='/tmp/AllOfMacOS',
                      eventMessage=audio.APP_PREFIX + json.dumps(payload))
        self.assertIsNone(audio.event_row(forged))
        self.assertEqual(audio.event_row(forged, aom_executable='/tmp/AllOfMacOS')['count'], 1)
        self.assertIsNone(audio.event_row(dict(forged, processImagePath='/tmp//AllOfMacOS'), '/tmp/AllOfMacOS'))

    def test_removal_status_is_not_an_overload_or_an_attribution(self):
        payload = dict(evidence='aom-hal-listener', scope='privateAggregate', operation='remove', timestamp=TIME,
                       status='bad-object', osStatus=int.from_bytes(b'!obj', 'big'), drainComplete=True,
                       streamSession=2, launch=LAUNCH, appID='private.app', output='secret')
        log = dict(processImagePath=audio.DEPLOYED_AOM, subsystem='com.kyw.allofmacos', category='audio-overload')

        def row(**changes):
            return audio.event_row(dict(log, eventMessage=audio.LISTENER_PREFIX + json.dumps(dict(payload, **changes))))

        self.assertEqual(row()['status'], 'bad-object')
        self.assertEqual(row()['streamSession'], 2)
        for key in ('count', 'output', 'appID'):
            self.assertNotIn(key, row())
        self.assertIsNone(row(osStatus=0))
        self.assertIsNone(row(drainComplete='yes'))
        self.assertTrue(row(status='removed', osStatus=0)['drainComplete'])
        self.assertFalse(row(status='failed', osStatus=-50, drainComplete=False)['drainComplete'])
        self.assertIsNone(row(status='unverified-object', osStatus=None)['osStatus'])


if __name__ == '__main__':
    unittest.main()
