"""Weekly training totals from an openGym state file, sent to the app with each sync reply."""
from datetime import date, timedelta
import glob
import json
import os

WEEKS = 8


def weeks(pattern, today=None):
    """[{monday, sessions, volume}], oldest first, or None when there is no readable workout log."""
    paths = sorted(glob.glob(pattern), key=os.path.getmtime) if pattern else []
    if not paths:
        return None
    try:
        with open(paths[-1], encoding='utf-8') as file:
            workouts = json.load(file)['workouts']
        today = today or date.today()
        first = today - timedelta(days=today.weekday() + 7 * (WEEKS - 1))
        totals = {}
        for workout in workouts:
            day = date.fromisoformat(workout['d'])
            if not first <= day <= today:
                continue
            total = totals.setdefault(day - timedelta(days=day.weekday()), [0, 0.0])
            total[0] += 1
            total[1] += float(workout.get('vol') or 0)
        return [{'monday': monday.isoformat(), 'sessions': count, 'volume': round(volume, 1)}
                for monday, (count, volume) in sorted(totals.items())]
    except (OSError, ValueError, KeyError, TypeError):
        return None  # Extra context only: it must never stop a sync.
