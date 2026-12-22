"""Loopback HTTP + local CLI integration tests; never use the deployed receiver or its DB."""
import datetime as dt
import http.client
import json
import os
from pathlib import Path
import sqlite3
import stat
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch

import archive

HERE = Path(__file__).resolve().parent
WEEK = '/api/nutrition/snapshot'
FULL = '/api/nutrition/archive'
PROGRAM = {'diet': 'balanced', 'floor': 'standard', 'training': 'both', 'distribution': 'even',
           'highDays': [5, 6], 'shiftPercent': 20, 'protein': 'moderate'}


def backup(**changes):
    return dict({'version': 1, 'app': 'Assiette', 'exportedAt': '2026-01-08T14:00:00.123Z',
                 'entries': [], 'weights': [], 'water': [], 'customFoods': [], 'favorites': [],
                 'exceptions': [], 'checkIns': [], 'healthDays': [], 'programPreferences': {},
                 'weekdayCalorieTargets': {'1': 1500}, 'profile': {'name': 'private example'}}, **changes)


class Integration(unittest.TestCase):
    def setUp(self):
        folder = self.enter_tempdir()
        self.path = Path(folder) / 'report.sqlite'
        self.env = {'SNAPSHOT_DB': str(self.path), 'READ_TOKEN': 'reader', 'WRITE_TOKEN': 'writer'}
        # receiver reads its deployment environment at import time. Never inherit real credentials.
        with patch.dict(os.environ, self.env, clear=True):
            import receiver
        self.patch = patch.multiple(receiver, DB=str(self.path), READ='reader', WRITE='writer')
        self.patch.start()
        self.addCleanup(self.patch.stop)
        # Seed the original schema and an existing weekly row to exercise upgrade-in-place.
        self.week = json.dumps({'version': 1, 'revision': 20, 'days': [{}] * 28}).encode()
        self.path.touch(mode=0o600)
        with sqlite3.connect(self.path) as db:
            db.execute('CREATE TABLE snapshot(id INTEGER PRIMARY KEY, revision INTEGER, body BLOB)')
            db.execute('INSERT INTO snapshot VALUES(1,20,?)', (self.week,))
        db.close()
        archive.initialize(self.path)

        class QuietHandler(receiver.Handler):
            def log_message(self, *args):
                pass

        self.server = receiver.ThreadingHTTPServer(('127.0.0.1', 0), QuietHandler)
        self.thread = threading.Thread(target=self.server.serve_forever, kwargs={'poll_interval': 0.01})
        self.thread.start()
        self.addCleanup(self.stop_server)

    def enter_tempdir(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        return tmp.name

    def stop_server(self):
        self.server.shutdown()
        self.thread.join()
        self.server.server_close()

    def request(self, method, path, token=None, body=None, headers=None):
        headers = dict(headers or {})
        if token:
            headers['Authorization'] = 'Bearer ' + token
        conn = http.client.HTTPConnection(*self.server.server_address, timeout=3)
        try:
            conn.request(method, path, body, headers)
            response = conn.getresponse()
            return response.status, response.read()
        finally:
            conn.close()

    def put(self, data, **headers):
        body = data if isinstance(data, bytes) else json.dumps(data).encode()
        return self.request('PUT', FULL, 'writer', body, headers)

    def cli(self, *args, success=True, env=None):
        proc = subprocess.run([sys.executable, '-B', HERE / 'archive.py', *map(str, args)],
                              env=self.env if env is None else env, capture_output=True, timeout=4)
        if success:
            self.assertEqual(proc.returncode, 0, proc.stderr)
        else:
            self.assertNotEqual(proc.returncode, 0)
        return proc.stdout

    def command(self, data, **headers):
        code, body = self.put(data, **headers)
        self.assertEqual(code, 200, body)
        result = json.loads(body)
        self.assertEqual(set(result), {'command'})
        return result['command']

    def test_archive_is_local_only_and_weekly_contract_survives(self):
        self.cli('export', success=False)
        raw = json.dumps(backup(), indent=2).encode()
        self.assertIsNone(self.command(raw))
        for token in ('reader', 'writer', None):
            self.assertEqual(self.request('GET', FULL, token)[0], 404)
        for path in (FULL, WEEK):
            for token in ('reader', None):
                self.assertEqual(self.request('PUT', path, token, raw)[0], 401)
        self.assertEqual(self.request('GET', WEEK, 'writer')[0], 401)
        self.assertEqual(self.request('GET', WEEK, 'reader'), (200, self.week))
        self.assertEqual(self.request('PUT', WEEK, 'writer', self.week)[0], 204)
        self.assertEqual(self.request('PUT', WEEK, 'writer', raw)[0], 400)
        self.assertEqual(self.request('PUT', WEEK, 'writer', json.dumps(backup(revision=21, days=[{}] * 28)))[0], 400)
        stale = self.week.replace(b'20', b'19')
        self.assertEqual(self.request('PUT', WEEK, 'writer', stale)[0], 409)
        days = [{'date': (dt.date(2026, 1, 1) + dt.timedelta(days=i)).isoformat(), 'status': 'missing'} for i in range(28)]
        newer = json.dumps(dict(version=1, revision=21, days=days, generatedAt='2026-01-28T00:00:00Z')).encode()
        self.assertEqual(self.request('PUT', WEEK, 'writer', newer)[0], 204)
        self.assertEqual(self.request('GET', WEEK, 'reader'), (200, newer))
        weekfile = self.path.with_suffix('.json')
        weekfile.write_bytes(newer)
        summary = subprocess.check_output([sys.executable, HERE / 'weekly_summary.py', '--file', weekfile,
                                           '--week-end', '2026-01-25', '--json'], env={}, timeout=4)
        self.assertEqual(json.loads(summary)['week']['days'], 7)
        self.assertEqual(self.cli('--db', self.path, 'export', env={}), raw)
        self.assertNotIn(b'private example', self.cli('status'))

    def test_fifo_ack_revision_and_atomicity(self):
        first = json.loads(self.cli('set', 1, 800))
        second = json.loads(self.cli('clear', 7))
        self.assertEqual(second['kcal'], None)
        rev = 'X-Assiette-Revision'
        ack = 'X-Assiette-Ack'
        before = backup()
        after = backup(profile=None, weights=[{'kg': 75}])
        self.assertEqual(self.command(before, **{rev: '12', ack: str(second['id'])}), first)
        self.assertEqual(self.command(before, **{rev: '12'}), first)  # lost response, same revision
        for headers in ({rev: '11'}, {rev: '12'}, {}):
            self.assertEqual(self.put(after, **headers, **{ack: str(first['id'])})[0], 409)
        self.assertEqual(json.loads(self.cli('export')), before)
        self.assertEqual([c['delivered'] for c in json.loads(self.cli('pending'))], [True, False])
        archive.initialize(self.path)  # startup is idempotent, even with a delivered command
        self.assertEqual(self.command(after, **{rev: '13', ack: str(first['id'])}), second)
        self.assertEqual(self.command(after, **{rev: '14', ack: str(first['id'])}), second)
        self.assertIsNone(self.command(after, **{rev: '15', ack: str(second['id'])}))
        self.assertEqual(json.loads(self.cli('pending')), [])
        new = json.loads(self.cli('set', 7, 10000))
        self.assertGreater(new['id'], second['id'])
        self.assertEqual(json.loads(self.cli('export')), after)
        self.assertEqual(json.loads(self.cli('status'))['archive']['revision'], 15)

    def test_invalid_uploads_do_not_store_or_ack(self):
        cmd = json.loads(self.cli('set', 2, 1750))
        good = backup()
        good.pop('profile')
        good.pop('weekdayCalorieTargets')
        self.assertEqual(self.command(good), cmd)
        ack = {'X-Assiette-Ack': str(cmd['id'])}
        for bad in [[], {'backup': good}, {k: v for k, v in good.items() if k != 'entries'}, b'{', b'\xff',
                    b'[' * 2000, backup(water={}), backup(app='other'), backup(version=True),
                    backup(healthDays=None), backup(programPreferences=[]), backup(exportedAt='yesterday'),
                    backup(exportedAt='2026-01-01'), backup(profile=[]), backup(weekdayCalorieTargets={'0': 1500})]:
            self.assertEqual(self.put(bad, **ack)[0], 400)
        for name, value in [('Content-Length', '-1'), ('Content-Length', 'q'), ('Transfer-Encoding', 'chunked'),
                            ('X-Assiette-Ack', '4.1'), ('X-Assiette-Ack', str(2**63)), ('X-Assiette-Revision', '0')]:
            self.assertEqual(self.put(good, **{name: value})[0], 400)
        self.assertEqual(self.put(b'', **{'Content-Length': str(32 * 1024**2 + 1)})[0], 413)
        self.assertEqual(self.command(good), cmd)
        self.assertEqual(json.loads(self.cli('export')), good)

    def test_archive_and_ack_roll_back_if_delivery_fails(self):
        first = json.loads(self.cli('set', 1, 1500))
        self.cli('clear', 1)
        before = backup()
        self.assertEqual(self.command(before), first)
        # Fail only the final SQL update, after archive replacement and ack deletion.
        with sqlite3.connect(self.path) as db:
            db.execute("""CREATE TRIGGER stop_delivery BEFORE UPDATE ON command
                       WHEN NEW.delivered = 1 AND OLD.delivered = 0
                       BEGIN SELECT RAISE(ABORT, 'simulated failure'); END""")
        db.close()
        code, _ = self.put(backup(water=[{'ml': 100}]), **{'X-Assiette-Ack': str(first['id'])})
        self.assertEqual(code, 503)
        self.assertEqual(json.loads(self.cli('export')), before)
        self.assertEqual([c['delivered'] for c in json.loads(self.cli('pending'))], [True, False])

    def test_private_db_and_cli_boundaries(self):
        new_db = self.path.with_suffix('.new')
        self.cli('--db', new_db, 'clear', 1, success=False)
        self.assertFalse(new_db.exists())
        archive.initialize(new_db)
        self.assertEqual(stat.S_IMODE(new_db.stat().st_mode), 0o600)
        new_db.chmod(0o644)
        self.cli('--db', new_db, 'status', success=False)
        for args in [('set', 1, 799), ('set', 7, 10001), ('set', 3, '801.5'), ('clear', 0), ('clear', 8)]:
            self.cli(*args, success=False)
        self.assertEqual(json.loads(self.cli('pending')), [])


    def write(self, data):
        path = self.path.with_name('edit.json')
        path.write_text(json.dumps(data))
        return path

    def test_full_replacement_applies_only_to_unchanged_phone_data(self):
        rev = 'X-Assiette-Revision'
        phone = backup(exportedAt='2026-01-08T14:00:00Z', entries=[{'id': 'a', 'day': '2026-01-08T00:00:00Z'}],
                       programPreferences=dict(PROGRAM, highDays=[5, 6]))
        self.assertIsNone(self.command(phone, **{rev: '30'}))
        edited = dict(phone, entries=[], weights=[{'date': '2026-01-08T07:00:00Z', 'kg': 74.2}])
        self.cli('replace', self.write(edited), '--revision', 29, success=False)  # edited from an old export
        self.cli('replace', self.write(phone), '--revision', 30, success=False)   # nothing to change
        bad = dict(edited, weights=[{'date': '2026-01-08T07:00:00.5Z', 'kg': 74.2}])
        self.cli('replace', self.write(bad), '--revision', 30, success=False)
        queued = json.loads(self.cli('replace', self.write(edited), '--revision', 30))

        # Same content, new export time, other row and Set order, and Apple Health days re-imported
        # meanwhile: still the base, so it is delivered with the phone's own Health days.
        health = [{'day': '2026-01-07T23:00:00Z', 'kcal': 2100}]
        again = dict(phone, exportedAt='2026-01-08T15:00:00Z', programPreferences=dict(PROGRAM, highDays=[6, 5]),
                     healthDays=health)
        self.cli('replace', self.write(dict(edited, programPreferences={})), '--revision', 30, success=False)
        command = self.command(again, **{rev: '31'})
        self.assertEqual(command, {'id': queued['id'], 'type': 'replace', 'backup': dict(edited, healthDays=health)})
        self.assertEqual(self.command(again, **{rev: '31'}), command)  # lost response: delivered again
        reasons = [h['reason'] for h in json.loads(self.cli('history'))]
        self.assertEqual(reasons.count(f"before-replace #{queued['id']}"), 1)

        applied = dict(edited, exportedAt='2026-01-08T15:01:00Z', healthDays=health)
        self.assertIsNone(self.command(applied, **{rev: '32', 'X-Assiette-Ack': str(queued['id']),
                                                   'X-Assiette-Ack-Status': 'applied'}))
        self.assertEqual(json.loads(self.cli('log'))[0]['status'], 'applied')
        self.assertEqual(json.loads(self.cli('export')), applied)
        before = [h for h in json.loads(self.cli('history')) if h['reason'].startswith('before-replace')][0]
        self.assertEqual(json.loads(self.cli('export', '--history', before['id']))['entries'], phone['entries'])

        # The phone logged something after the export: the replacement is dropped, the phone wins.
        stale = json.loads(self.cli('replace', self.write(dict(applied, weights=[])), '--revision', 32))
        logged = dict(applied, water=[{'day': '2026-01-08T00:00:00Z', 'createdAt': '2026-01-08T16:00:00Z', 'ml': 250}])
        self.assertIsNone(self.command(logged, **{rev: '33'}))
        self.assertEqual(json.loads(self.cli('log'))[0], dict(json.loads(self.cli('log'))[0], id=stale['id'],
                                                               status='conflict'))
        self.assertEqual(json.loads(self.cli('export')), logged)
        self.assertEqual(self.put(logged, **{rev: '34', 'X-Assiette-Ack-Status': 'maybe'})[0], 400)

    def test_lost_ack_after_replacement_counts_as_applied(self):
        phone = backup(exportedAt='2026-01-08T14:00:00Z', programPreferences=PROGRAM)
        self.command(phone, **{'X-Assiette-Revision': '40'})
        edited = dict(phone, weights=[{'date': '2026-01-08T07:00:00Z', 'kg': 80}])
        queued = json.loads(self.cli('replace', self.write(edited), '--revision', 40))
        self.assertEqual(self.command(phone, **{'X-Assiette-Revision': '41'})['id'], queued['id'])
        weekday = json.loads(self.cli('set', 3, 1900))
        # The phone applied it but crashed before saving the acknowledgement.
        self.assertEqual(self.command(dict(edited, exportedAt='2026-01-08T14:05:00Z'),
                                      **{'X-Assiette-Revision': '42'}), weekday)
        self.assertEqual([c['status'] for c in json.loads(self.cli('log'))], ['pending', 'applied'])

    def test_first_release_queue_is_migrated(self):
        with sqlite3.connect(self.path) as db:
            db.execute('DROP TABLE command')
            db.execute('CREATE TABLE weekday_command(id INTEGER PRIMARY KEY AUTOINCREMENT, weekday INTEGER, '
                       'kcal INTEGER, delivered INTEGER NOT NULL DEFAULT 0)')
            db.execute('INSERT INTO weekday_command(weekday, kcal) VALUES(2, 1600)')
        db.close()
        archive.initialize(self.path)
        self.assertEqual([(c['weekday'], c['kcal'], c['status']) for c in json.loads(self.cli('pending'))],
                         [(2, 1600, 'pending')])
        self.assertEqual(json.loads(self.cli('cancel')), {'cancelled': 1})


    def test_dated_weekday_changes_wait_for_their_day(self):
        future = json.loads(self.cli('set', 7, 2050, '--from', '2099-01-05'))
        past = json.loads(self.cli('set', 1, 1500, '--from', '2020-01-06'))
        self.assertTrue(future['from'].startswith('2099-01-0'))
        self.assertEqual(self.command(backup(), **{'X-Assiette-Revision': '50'})['id'], past['id'])
        self.assertIsNone(self.command(backup(), **{'X-Assiette-Revision': '51', 'X-Assiette-Ack': str(past['id'])}))
        self.assertEqual([c['id'] for c in json.loads(self.cli('pending'))], [future['id']])

    def plan_cli(self, *args, success=True):
        proc = subprocess.run([sys.executable, '-I', '-B', HERE / 'nutrition_plan.py', '--plan', self.plan,
                               *map(str, args)], env=self.env, capture_output=True, timeout=4)
        self.assertEqual(proc.returncode == 0, success, proc.stderr)
        return json.loads(proc.stdout) if success else proc.stderr

    def test_plan_weeks_adjustments_and_apply(self):
        self.plan = self.path.with_name('plan.json')
        self.plan.write_text(json.dumps({'phases': [
            {'name': 'cut', 'from': '2099-01-05', 'to': '2099-01-18', 'weekdays': 1700, 'saturday': 2050, 'sunday': 2050},
            {'name': 'maintien', 'from': '2099-01-19', 'to': '2099-02-01', 'weekdays': 2250, 'saturday': 3000, 'sunday': 2550},
        ]}))
        cut = self.plan_cli('week', '2099-01-05')
        self.assertEqual([d['kcal'] for d in cut['days']], [1700] * 5 + [2050, 2050])
        self.assertEqual(cut['average'], 1800)
        self.assertIn('warning', self.plan_cli('week', '2099-01-19'))  # the plan ends in under 3 weeks
        self.plan_cli('week', '2099-01-06', success=False)  # not a Monday
        self.plan_cli('adjust', '--from', '2099-01-19', '--weekdays', -100, '--reason', 'dérive')
        self.assertEqual([d['kcal'] for d in self.plan_cli('week', '2099-01-19')['days']], [2150] * 5 + [3000, 2550])

        applied = self.plan_cli('apply', '2099-01-05')
        self.assertEqual(len(applied['queued']), 7)
        self.assertEqual(self.plan_cli('apply', '2099-01-05')['queued'], [])  # re-running adds nothing
        pending = json.loads(self.cli('pending'))
        self.assertEqual([(c['weekday'], c['kcal']) for c in pending], [(d, 1700) for d in range(1, 6)] + [(6, 2050), (7, 2050)])
        self.assertTrue(all(c['from'] == pending[0]['from'] for c in pending))
        self.assertIsNone(self.command(backup()))  # nothing before that Monday

        bad = self.path.with_name('gap.json')
        bad.write_text(json.dumps({'phases': [dict(name='a', **{'from': '2099-01-05', 'to': '2099-01-10'}, weekdays=1700,
                                                   saturday=2050, sunday=2050),
                                              dict(name='b', **{'from': '2099-01-12', 'to': '2099-01-18'}, weekdays=1700,
                                                   saturday=2050, sunday=2050)]}))
        self.plan = bad
        self.plan_cli('week', '2099-01-05', success=False)


    def test_recovery_days_are_optional_validated_and_never_cause_conflicts(self):
        rev = 'X-Assiette-Revision'
        night = {'day': '2026-01-07T23:00:00Z', 'hrvNightMs': 55.2, 'restingHeartRate': 51}
        self.assertEqual(self.put(backup(recoveryDays=[{'hrvMs': 40}]), **{rev: '60'})[0], 400)
        self.assertEqual(self.put(backup(recoveryDays={}), **{rev: '60'})[0], 400)
        phone = backup(exportedAt='2026-01-08T14:00:00Z', programPreferences=PROGRAM, recoveryDays=[night])
        self.assertIsNone(self.command(phone, **{rev: '60'}))
        self.assertEqual(json.loads(self.cli('recovery', '--days', 1)), [night])
        edited = dict(phone, weights=[{'date': '2026-01-08T07:00:00Z', 'kg': 70}], recoveryDays=[])
        queued = json.loads(self.cli('replace', self.write(edited), '--revision', 60))
        # Health re-read on the phone meanwhile: same base, delivered with the phone's own recovery days.
        newer = [night, dict(night, day='2026-01-08T23:00:00Z')]
        command = self.command(dict(phone, recoveryDays=newer), **{rev: '61'})
        self.assertEqual(command['id'], queued['id'])
        self.assertEqual(command['backup']['recoveryDays'], newer)
        # A phone that never sent any receives none back.
        older = backup(exportedAt='2026-01-09T14:00:00Z', programPreferences=PROGRAM)
        self.assertIsNone(self.command(older, **{rev: '62', 'X-Assiette-Ack': str(queued['id'])}))
        self.assertEqual(json.loads(self.cli('recovery')), [])
        queued = json.loads(self.cli('replace', self.write(dict(older, weights=[{'date': '2026-01-09T07:00:00Z', 'kg': 71}], recoveryDays=[night])),
                                     '--revision', 62))
        self.assertNotIn('recoveryDays', self.command(older, **{rev: '63'})['backup'])

    def test_weekly_recovery_block_flags_strain_against_the_60_day_baseline(self):
        import weekly_summary as ws
        zone = ws.ZoneInfo('Europe/Paris')
        sunday = dt.date(2026, 12, 6)

        def days(week_hrv, week_rhr):
            rows = []
            for back in range(66, -1, -1):
                day = sunday - dt.timedelta(days=back)
                midnight = dt.datetime.combine(day, dt.time(), zone).astimezone(dt.timezone.utc)
                in_week = back < 7
                rows.append({'day': midnight.strftime('%Y-%m-%dT%H:%M:%SZ'),
                             'hrvNightMs': week_hrv if in_week else (55 if back % 2 else 65),
                             'restingHeartRate': week_rhr if in_week else (50 if back % 2 else 54),
                             'sleepMinutes': 400 if in_week else 450, 'steps': 8000})
            return {'recoveryDays': rows}

        tired = ws.recovery(days(42, 60), sunday, zone)
        self.assertEqual(tired['hrvSource'], 'hrvNightMs')
        self.assertEqual(tired['metrics']['hrv']['baselineDays'], 60)
        self.assertEqual(len(tired['strainedDays']), 7)
        self.assertTrue(any(f.startswith('fatigue probable') for f in tired['flags']))
        self.assertTrue(any(f.startswith('sommeil en baisse') for f in tired['flags']))
        self.assertIn('VFC (ms) nuit', ws.recovery_markdown(tired))

        fresh = ws.recovery(days(62, 51), sunday, zone)
        self.assertEqual(fresh['strainedDays'], [])
        self.assertFalse([f for f in fresh['flags'] if 'fatigue' in f or 'VFC' in f])

        self.assertFalse(ws.recovery(backup(), sunday, zone)['available'])  # archive from an older app
        short = days(42, 60)
        short['recoveryDays'] = short['recoveryDays'][-10:]
        self.assertIn('insuffisante', ' '.join(ws.recovery(short, sunday, zone)['flags']))

        archive_file = self.write(days(42, 60))
        week = self.path.with_name('week.json')
        week.write_text(json.dumps({'version': 1, 'generatedAt': '2026-12-06T17:00:00Z', 'timeZone': 'Europe/Paris',
                                    'days': [{'date': (sunday - dt.timedelta(days=i)).isoformat(), 'status': 'missing'}
                                             for i in range(27, -1, -1)]}))
        out = json.loads(subprocess.check_output(
            [sys.executable, '-I', HERE / 'weekly_summary.py', '--file', week, '--archive', archive_file,
             '--week-end', '2026-12-06', '--json'], env=self.env))
        self.assertEqual(len(out['recovery']['strainedDays']), 7)


class Training(unittest.TestCase):
    def test_weekly_totals_and_unreadable_logs(self):
        import training
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'state-a.json'
            path.write_text(json.dumps({'workouts': [
                {'d': '2030-01-07', 'vol': 1000}, {'d': '2030-01-13', 'vol': 500.5}, {'d': '2030-01-14', 'vol': None},
                {'d': '2029-01-01', 'vol': 9}, {'d': '2030-02-01', 'vol': 9}]}))
            pattern = str(Path(folder) / 'state-*.json')
            self.assertEqual(training.weeks(pattern, dt.date(2030, 1, 15)), [
                {'monday': '2030-01-07', 'sessions': 2, 'volume': 1500.5},
                {'monday': '2030-01-14', 'sessions': 1, 'volume': 0.0}])
            path.write_text('{broken')
            self.assertIsNone(training.weeks(pattern))
        self.assertIsNone(training.weeks(None))
        self.assertIsNone(training.weeks('/nonexistent/*.json'))


if __name__ == '__main__':
    unittest.main()
