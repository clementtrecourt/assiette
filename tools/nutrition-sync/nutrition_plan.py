#!/usr/bin/env python3
"""Weekly calorie targets from a dated phase plan, queued for the Assiette app.

The plan (JSON, default ~/.config/nutrition-sync/plan.json) lists phases with Monday-Friday,
Saturday and Sunday kcal, plus optional dated adjustments (kcal added to each kind of day).

  nutrition_plan.py week [MONDAY]     targets of that week (default: the coming Monday)
  nutrition_plan.py apply [MONDAY]    queue them in archive.py, effective MONDAY at 00:00
  nutrition_plan.py adjust --from D [--to D] --weekdays N [--saturday N] [--sunday N] --reason TEXT
"""
import argparse
from contextlib import closing
from datetime import date, timedelta
import json
import os
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))  # archive.py sits next to this file, also under -I.
import archive  # noqa: E402

DEFAULT_PLAN = Path.home() / '.config' / 'nutrition-sync' / 'plan.json'
KINDS = ('weekdays', 'saturday', 'sunday')


def load(path):
    plan = json.loads(Path(path).read_text())
    phases = plan.get('phases')
    if not isinstance(phases, list) or not phases:
        raise ValueError('plan needs a non-empty "phases" list')
    previous = None
    for p in phases:
        p['_from'], p['_to'] = date.fromisoformat(p['from']), date.fromisoformat(p['to'])
        if p['_to'] < p['_from'] or (previous and p['_from'] != previous + timedelta(days=1)):
            raise ValueError(f'phase "{p["name"]}" must start the day after the previous one ends')
        for kind in KINDS:
            if type(p.get(kind)) is not int or not 800 <= p[kind] <= 10000:
                raise ValueError(f'phase "{p["name"]}": {kind} must be an integer from 800 to 10000')
        previous = p['_to']
    for a in plan.setdefault('adjustments', []):
        a['_from'] = date.fromisoformat(a['from'])
        a['_to'] = date.fromisoformat(a['to']) if a.get('to') else date.max
    return plan


def kind_of(day):
    return {5: 'saturday', 6: 'sunday'}.get(day.weekday(), 'weekdays')


def target(plan, day):
    phase = next((p for p in plan['phases'] if p['_from'] <= day <= p['_to']), None)
    if phase is None:
        return None
    kind = kind_of(day)
    delta = sum(a.get(kind, 0) for a in plan['adjustments'] if a['_from'] <= day <= a['_to'])
    return dict(date=day.isoformat(), weekday=day.isoweekday(), phase=phase['name'], planned=phase[kind],
                adjustment=delta, kcal=min(10000, max(800, phase[kind] + delta)))


def week(plan, monday):
    days = [target(plan, monday + timedelta(days=i)) for i in range(7)]
    result = dict(monday=monday.isoformat(), days=days)
    known = [d for d in days if d]
    if known:
        result['average'] = round(sum(d['kcal'] for d in known) / len(known))
    last = plan['phases'][-1]['_to']
    if len(known) < 7:
        result['warning'] = f'the plan ends on {last.isoformat()}: ask Clem what comes next'
    elif (last - monday).days < 21:
        result['warning'] = f'the plan ends on {last.isoformat()}, in under 3 weeks: ask Clem what comes next'
    return result


def coming_monday(today=None):
    today = today or date.today()
    return today + timedelta(days=(7 - today.weekday()) % 7)


def apply(plan, monday, db_path):
    summary = week(plan, monday)
    if len([d for d in summary['days'] if d]) < 7:
        sys.exit(summary['warning'])
    start = archive.local_midnight_utc(monday.isoformat())
    queued = []
    with closing(archive.connect(db_path)) as db, db:
        for d in summary['days']:
            same = db.execute('''SELECT 1 FROM command WHERE kind='weekday' AND status IS NULL
                                 AND weekday=? AND kcal=? AND not_before IS ?''', (d['weekday'], d['kcal'], start))
            if same.fetchone():
                continue
            # A newer plan replaces older targets still waiting for the same Monday.
            db.execute('''DELETE FROM command WHERE kind='weekday' AND status IS NULL AND delivered=0
                          AND weekday=? AND not_before IS ?''', (d['weekday'], start))
            queued.append(archive.queue_weekday(db, d['weekday'], d['kcal'], start))
    return dict(summary, queued=queued)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--plan', default=os.getenv('NUTRITION_PLAN', DEFAULT_PLAN))
    parser.add_argument('--db', default=os.getenv('SNAPSHOT_DB'), help='receiver SQLite path (default: SNAPSHOT_DB)')
    subs = parser.add_subparsers(dest='action', required=True)
    for action in ('week', 'apply'):
        subs.add_parser(action).add_argument('monday', nargs='?', type=date.fromisoformat)
    adjust = subs.add_parser('adjust', help='record a dated kcal adjustment in the plan file')
    adjust.add_argument('--from', dest='start', required=True, type=date.fromisoformat)
    adjust.add_argument('--to', dest='end', type=date.fromisoformat, help='last day (default: open-ended)')
    for kind in KINDS:
        adjust.add_argument('--' + kind, type=int, default=0, help=f'kcal added on {kind}')
    adjust.add_argument('--reason', required=True)
    args = parser.parse_args()
    try:
        plan = load(args.plan)
    except (OSError, ValueError, KeyError) as exc:
        sys.exit(f'Plan: {exc}')
    if args.action == 'adjust':
        raw = json.loads(Path(args.plan).read_text())
        entry = {'from': args.start.isoformat(), 'reason': args.reason}
        if args.end:
            entry['to'] = args.end.isoformat()
        entry.update({k: getattr(args, k) for k in KINDS if getattr(args, k)})
        raw.setdefault('adjustments', []).append(entry)
        Path(args.plan).write_text(json.dumps(raw, ensure_ascii=False, indent=2) + '\n')
        result = entry
    else:
        monday = args.monday or coming_monday()
        if monday.weekday() != 0:
            sys.exit(f'{monday} is not a Monday')
        if args.action == 'week':
            result = week(plan, monday)
        else:
            if not args.db:
                sys.exit('set SNAPSHOT_DB or supply --db PATH')
            result = apply(plan, monday, args.db)
    print(json.dumps(result, ensure_ascii=False, indent=1))


if __name__ == '__main__':
    os.umask(0o077)
    main()
