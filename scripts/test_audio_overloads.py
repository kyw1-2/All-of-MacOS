#!/usr/bin/env python3
"""Sanitized examples of the two overload sources, never joined."""
from importlib.machinery import SourceFileLoader
import json
from pathlib import Path
import unittest

audio = SourceFileLoader("audio_overloads", str(Path(__file__).with_name("audio-overloads.py"))).load_module()
TIME = "2026-12-15 18:01:17.556843+0900"


class AudioOverloadTests(unittest.TestCase):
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
        for key in ('output', 'trackedAOMTaps', 'recentDefaultChangeMS', 'recentWakeMS'):
            self.assertIsNone(row[key])
        self.assertNotRegex(json.dumps(row), 'sensitive|secretDevice')
        self.assertIsNone(audio.event_row(dict(report, processImagePath='/usr/bin/unrelated')))
        self.assertIsNone(audio.event_row(dict(report, timestamp='a timestamp')))

    def test_grouped_lost_context_is_not_enriched_into_an_individual_notice(self):
        payload = dict(evidence='aom-hal-notice', scope='privateAggregate', timestamp=TIME,
                       status='notice', count=1, output='out-00000000cafebabe', transport='AirPlay',
                       identityEvidence='listener-object-validated-at-drain', trackedAOMTaps=0,
                       ioBufferFrames=128, bufferEvidence='last-aggregate-callback',
                       recentDefaultChangeMS=13, recentWakeMS=5001, appID='private.app')
        log = dict(processImagePath='/Applications/All of MacOS.app/Contents/MacOS/AllOfMacOS',
                   subsystem='com.kyw.allofmacos', category='audio-overload')

        def row(**changes):
            return audio.event_row(dict(log, eventMessage=audio.APP_PREFIX + json.dumps(dict(payload, **changes))))

        parsed = row()
        self.assertEqual(parsed['timeBasis'], 'notice-delivery')
        self.assertEqual(parsed['trackedAOMTaps'], 0)
        self.assertEqual(parsed['output'], payload['output'])
        self.assertEqual(parsed['ioBufferFrames'], 128)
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


if __name__ == '__main__':
    unittest.main()
