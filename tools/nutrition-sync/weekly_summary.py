#!/usr/bin/env python3
"""Weekly nutrition summary for the Sunday openGym job, from the Assiette snapshot.

Usage:
  weekly_summary.py                      # fetch with ~/.config/nutrition-sync/reader.curl
  weekly_summary.py --file report.json   # read a saved snapshot
  options: --week-end YYYY-MM-DD (default: the latest Sunday on or before today), --json,
           --archive FILE (an `archive.py export`; default: the receiver DB in SNAPSHOT_DB / service.env)

The recovery block compares the week's Apple Health means (HRV, resting heart rate, sleep,
steps) with the 60 days before it. HRV follows Plews / Hopkins: ln(HRV), normal band = baseline
mean ± 0.5 SD (smallest worthwhile change); the 7-day mean is judged against that band.

Prints French Markdown (or JSON) and never prints credentials. Exit code 0 even when the
snapshot is missing or stale: the job reports it and carries on with openGym.
"""
import argparse
from contextlib import closing
import datetime as dt
import json
import math
import os
from pathlib import Path
import subprocess
import sys
from statistics import mean, stdev
from zoneinfo import ZoneInfo

sys.path.insert(0, str(Path(__file__).resolve().parent))  # archive.py sits next to this file, also under -I.
import archive  # noqa: E402

READER = os.path.expanduser("~/.config/nutrition-sync/reader.curl")
MACROS = (("kcal", "kcal"), ("proteinG", "protéines"), ("carbsG", "glucides"), ("fatG", "lipides"))
STALE_HOURS = 36
SERVICE_ENV = os.path.expanduser("~/.config/nutrition-sync/service.env")
BASELINE_DAYS = 60
MIN_BASELINE = 14  # fewer days than this and the baseline is too noisy to judge a week
STRAIN_DAYS = 3  # days with HRV under and resting HR over baseline that raise the fatigue flag


def fetch():
    """Returns (report or None, problem or None)."""
    if not os.path.exists(READER):
        return None, "configuration du lecteur absente"
    proc = subprocess.run(["curl", "--silent", "--show-error", "--max-time", "8", "--config", READER,
                           "--write-out", "\n%{http_code}"], capture_output=True, text=True)
    if proc.returncode != 0:
        return None, f"serveur injoignable (curl {proc.returncode})"
    body, _, code = proc.stdout.rpartition("\n")
    if code == "404":
        return None, "aucun relevé reçu de l’iPhone pour l’instant"
    if code != "200":
        return None, f"réponse HTTP {code}"
    return json.loads(body), None


def week_stats(days, start, end):
    week = [d for d in days if start <= d["date"] <= end]
    usable = [d for d in week if d["status"] == "logged" and d.get("intake")]
    intake = {}
    for key, _ in MACROS:
        values = [d["intake"][key] for d in usable if d["intake"].get(key) is not None]
        intake[key] = round(mean(values)) if values else None
    matched = [d for d in usable if d.get("targets") and d["targets"].get("kcal")]
    targets, adherence = {}, {}
    for key, _ in MACROS:
        pairs = [(d["intake"][key], d["targets"][key]) for d in matched
                 if d["intake"].get(key) is not None and d["targets"].get(key)]
        targets[key] = round(mean(t for _, t in pairs)) if pairs else None
        adherence[key] = round(100 * sum(i for i, _ in pairs) / sum(t for _, t in pairs)) if pairs else None
    trend = [d for d in week if d.get("trendKg") is not None]
    expenditure = [d["expenditureKcal"] for d in week if d.get("expenditureKcal") is not None]
    return {
        "start": start, "end": end,
        "days": len(week),
        "logged": len(usable),
        "fromHealth": sum(1 for d in usable if d.get("source") == "health"),
        "missing": [d["date"] for d in week if d["status"] == "missing"],
        "excluded": [d["date"] for d in week if d["status"] == "excluded"],
        "inProgress": [d["date"] for d in week if d["status"] == "in_progress"],
        "weighIns": sum(1 for d in week if d.get("weightKg") is not None),
        "intake": intake,
        "targets": targets,
        "adherencePercent": adherence,
        "matchedDays": len(matched),
        "trendEndKg": round(trend[-1]["trendKg"], 2) if trend else None,
        "expenditureKcal": round(expenditure[-1]) if expenditure else None,
    }


def summarize(report, week_end=None):
    zone = ZoneInfo(report.get("timeZone") or "Europe/Paris")
    today = dt.datetime.now(zone).date()
    if week_end is None:
        week_end = today - dt.timedelta(days=(today.weekday() + 1) % 7)  # latest Sunday
    start = week_end - dt.timedelta(days=6)
    days = sorted(report["days"], key=lambda d: d["date"])
    iso = dt.date.isoformat
    this = week_stats(days, iso(start), iso(week_end))
    prev = week_stats(days, iso(start - dt.timedelta(days=7)), iso(start - dt.timedelta(days=1)))
    generated = dt.datetime.fromisoformat(report["generatedAt"].replace("Z", "+00:00"))
    age_h = (dt.datetime.now(dt.timezone.utc) - generated).total_seconds() / 3600
    first, last = days[0]["date"], days[-1]["date"]
    change = None
    if this["trendEndKg"] is not None and prev["trendEndKg"] is not None:
        change = round(this["trendEndKg"] - prev["trendEndKg"], 2)
    flags = []
    if age_h > STALE_HOURS:
        flags.append(f"relevé ancien ({age_h:.0f} h)")
    if last < iso(week_end):
        flags.append(f"le relevé s’arrête au {last}, avant la fin de semaine")
    if this["logged"] < 4:
        flags.append(f"journal peu exploitable ({this['logged']} jours)")
    if this["weighIns"] < 3:
        flags.append(f"peu de pesées ({this['weighIns']})")
    return {
        "generatedAt": report["generatedAt"], "syncAgeHours": round(age_h, 1),
        "snapshotRange": [first, last], "goal": report.get("goal"),
        "week": this, "previousWeek": prev, "trendChangeKg": change, "flags": flags,
    }


def load_archive(path=None):
    """Returns (archive dict or None, problem or None). Reads the receiver DB read-only."""
    if path:
        with open(path) as f:
            return json.load(f), None
    db = os.getenv("SNAPSHOT_DB")
    if not db and os.path.exists(SERVICE_ENV):
        with open(SERVICE_ENV) as f:
            db = next((line.split("=", 1)[1].strip().strip('"') for line in f
                       if line.startswith("SNAPSHOT_DB=")), None)
    if not db:
        return None, "base de l’archive introuvable"
    try:
        with closing(archive.connect(db, "ro")) as conn:
            row = conn.execute("SELECT body FROM archive WHERE id=1").fetchone()
    except (OSError, archive.sqlite3.Error) as exc:
        return None, f"archive illisible ({type(exc).__name__})"
    return (json.loads(row[0]), None) if row else (None, "aucune archive reçue")


def recovery_series(rows, zone):
    """{date: row} keyed by local date (the app stores local midnights as UTC instants)."""
    series = {}
    for row in rows:
        stamp = dt.datetime.fromisoformat(row["day"].replace("Z", "+00:00"))
        series[stamp.astimezone(zone).date()] = row
    return series


def metric(series, days, key):
    return [(d, series[d][key]) for d in days if d in series and series[d].get(key) is not None]


def recovery(archive_data, week_end, zone):
    rows = (archive_data or {}).get("recoveryDays") or []
    if not rows:
        return {"available": False, "reason": "aucune donnée de récupération dans l’archive (app pas à jour, "
                                              "Santé non autorisée ou pas encore synchronisée)"}
    series = recovery_series(rows, zone)
    week = [week_end - dt.timedelta(days=i) for i in range(6, -1, -1)]
    base = [week[0] - dt.timedelta(days=i) for i in range(BASELINE_DAYS, 0, -1)]
    # Night HRV is the cleaner signal; fall back to the whole-day mean when the watch logs too few nights.
    hrv_key = "hrvNightMs" if len(metric(series, base, "hrvNightMs")) >= MIN_BASELINE else "hrvMs"
    out = {"available": True, "lastDay": max(series).isoformat(), "hrvSource": hrv_key, "metrics": {}, "flags": []}
    specs = (("hrv", hrv_key, True), ("restingHeartRate", "restingHeartRate", False),
             ("sleepMinutes", "sleepMinutes", False), ("steps", "steps", False),
             ("activeKcal", "activeKcal", False), ("respiratoryRate", "respiratoryRate", False),
             ("wristTemperatureC", "wristTemperatureC", False), ("vo2Max", "vo2Max", False))
    for name, key, log in specs:
        this, ref = metric(series, week, key), metric(series, base, key)
        if not this and not ref:
            continue
        values = [math.log(v) for _, v in ref if v > 0] if log else [v for _, v in ref]
        item = {"week": round(mean(v for _, v in this), 1) if this else None, "weekDays": len(this),
                "baseline": None, "baselineDays": len(ref)}
        if len(values) >= MIN_BASELINE:
            centre, sd = mean(values), stdev(values)
            if log:
                item.update(baseline=round(math.exp(centre), 1),
                            band=[round(math.exp(centre - 0.5 * sd), 1), round(math.exp(centre + 0.5 * sd), 1)])
                if this:
                    item["weekLn"] = round(mean(math.log(v) for _, v in this if v > 0), 3)
            else:
                item.update(baseline=round(centre, 1), band=[round(centre - 0.5 * sd, 1), round(centre + 0.5 * sd, 1)])
            if item["week"] is not None:
                item["delta"] = round(item["week"] - item["baseline"], 1)
        out["metrics"][name] = item
    hrv, rhr = out["metrics"].get("hrv", {}), out["metrics"].get("restingHeartRate", {})
    if hrv.get("baseline") and rhr.get("baseline"):
        strained = [d.isoformat() for d in week if d in series
                    and (series[d].get(hrv_key) or math.inf) < hrv["baseline"]
                    and (series[d].get("restingHeartRate") or -math.inf) > rhr["baseline"]]
        out["strainedDays"] = strained
        if len(strained) >= STRAIN_DAYS:
            out["flags"].append(f"fatigue probable : VFC sous la base et FC repos au-dessus {len(strained)} jours sur 7")
        if hrv.get("week") is not None and hrv["week"] < hrv["band"][0] and rhr.get("week") is not None \
                and rhr["week"] > rhr["band"][1]:
            out["flags"].append("moyenne 7 j : VFC sous la bande normale et FC repos au-dessus")
    elif hrv.get("week") is None and rhr.get("week") is None:
        out["flags"].append("pas de VFC ni de FC repos cette semaine (montre non portée ?)")
    else:
        out["flags"].append(f"base VFC / FC repos insuffisante (< {MIN_BASELINE} jours sur {BASELINE_DAYS})")
    sleep = out["metrics"].get("sleepMinutes", {})
    if sleep.get("week") is not None and sleep.get("baseline") and sleep["week"] < sleep["baseline"] - 30:
        out["flags"].append(f"sommeil en baisse : {hm(sleep['week'])} vs {hm(sleep['baseline'])} de base")
    if max(series) < week_end - dt.timedelta(days=1):
        out["flags"].append(f"données Santé arrêtées au {max(series).isoformat()}")
    return out


def hm(minutes):
    return "—" if minutes is None else f"{int(minutes // 60)} h {int(minutes % 60):02d}"


def recovery_markdown(block):
    if not block.get("available"):
        return f"**Récupération (Apple Santé)** : indisponible ({block.get('reason')})."
    labels = (("hrv", "VFC (ms)" + (" nuit" if block["hrvSource"] == "hrvNightMs" else " jour"), None),
              ("restingHeartRate", "FC repos (bpm)", None), ("sleepMinutes", "Sommeil", hm),
              ("steps", "Pas", None), ("activeKcal", "Énergie active (kcal)", None),
              ("respiratoryRate", "Fréq. respiratoire", None), ("wristTemperatureC", "Temp. poignet (°C)", None),
              ("vo2Max", "VO2max", None))
    lines = ["**Récupération (Apple Santé) · 7 j vs 60 j avant**", "",
             "| | Semaine | Base 60 j | Bande normale | Écart |", "|---|---|---|---|---|"]
    for key, label, show in labels:
        m = block["metrics"].get(key)
        if not m:
            continue
        show = show or (lambda v: fmt(v))
        band = m.get("band")
        delta = m.get("delta")
        lines.append(f"| {label} | {show(m['week'])} ({m['weekDays']} j) | {show(m['baseline'])} ({m['baselineDays']} j) | "
                     f"{'—' if not band else show(band[0]) + ' – ' + show(band[1])} | "
                     f"{'—' if delta is None else (f'{delta:+.0f} min' if key == 'sleepMinutes' else f'{delta:+g}')} |")
    if block.get("strainedDays") is not None:
        lines.append("")
        lines.append(f"Jours VFC basse + FC repos haute : {len(block['strainedDays'])}/7"
                     + (f" ({', '.join(block['strainedDays'])})" if block["strainedDays"] else "") + ".")
    if block["flags"]:
        lines.append("⚠️ " + " ; ".join(block["flags"]) + ".")
    return "\n".join(lines)


def fmt(value, unit=""):
    return "—" if value is None else f"{value}{unit}"


def markdown(summary):
    w, p = summary["week"], summary["previousWeek"]
    goal = summary.get("goal") or {}
    kinds = {"lose": "perte", "maintain": "maintien", "gain": "prise"}
    lines = [f"**Nutrition Assiette · semaine du {w['start']} au {w['end']}**",
             f"Dernière synchro : {summary['generatedAt']} (il y a {summary['syncAgeHours']} h)."]
    if goal:
        lines.append(f"Objectif : {kinds.get(goal.get('kind'), goal.get('kind'))}, "
                     f"{goal.get('weeklyRatePercent', 0):.2f} %/sem"
                     + (f", cible {goal['targetWeightKg']} kg" if goal.get("targetWeightKg") else "") + ".")
    cover = f"Journal exploitable {w['logged']}/{w['days']} jours"
    if w["fromHealth"]:
        cover += f" (dont {w['fromHealth']} via Apple Santé)"
    if w["inProgress"]:
        cover += " · dimanche en cours, non compté"
    if w["excluded"]:
        cover += f" · {len(w['excluded'])} jour(s) exclu(s)"
    lines.append(cover + f" · {w['weighIns']} pesée(s).")
    lines += ["", "| | Moyenne semaine | Cible (jours appariés) | Écart | Sem. précédente |", "|---|---|---|---|---|"]
    for key, label in MACROS:
        unit = " kcal" if key == "kcal" else " g"
        mean_v, target = w["intake"][key], w["targets"][key]
        delta = None if mean_v is None or target is None else mean_v - target
        pct = w["adherencePercent"][key]
        lines.append(f"| {label} | {fmt(mean_v, unit)} | {fmt(target, unit)} | "
                     f"{'—' if delta is None else f'{delta:+d}{unit} ({pct} %)'} | {fmt(p['intake'][key], unit)} |")
    lines.append("")
    trend = f"Tendance poids : {fmt(w['trendEndKg'], ' kg')}"
    if summary["trendChangeKg"] is not None:
        trend += f" ({summary['trendChangeKg']:+.2f} kg vs semaine précédente)"
    lines.append(trend + f" · dépense estimée {fmt(w['expenditureKcal'], ' kcal/j')}.")
    if summary["flags"]:
        lines.append("⚠️ " + " ; ".join(summary["flags"]) + ".")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--file")
    parser.add_argument("--week-end", type=dt.date.fromisoformat)
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--archive", help="archive.py export file instead of the receiver DB")
    args = parser.parse_args()
    if args.file:
        with open(args.file) as f:
            report, problem = json.load(f), None
    else:
        report, problem = fetch()
    data, missing = load_archive(args.archive)
    if report is None:
        zone = ZoneInfo("Europe/Paris")
        today = dt.datetime.now(zone).date()
        week_end = args.week_end or today - dt.timedelta(days=(today.weekday() + 1) % 7)
        block = recovery(data, week_end, zone) if data else {"available": False, "reason": missing}
        print(json.dumps({"error": problem, "recovery": block}, ensure_ascii=False) if args.json
              else f"**Nutrition Assiette** : indisponible ({problem}). Bilan openGym sans contexte nutrition.\n\n"
              + recovery_markdown(block))
        return
    summary = summarize(report, args.week_end)
    zone = ZoneInfo(report.get("timeZone") or "Europe/Paris")
    week_end = dt.date.fromisoformat(summary["week"]["end"])
    summary["recovery"] = recovery(data, week_end, zone) if data else {"available": False, "reason": missing}
    print(json.dumps(summary, ensure_ascii=False, indent=2) if args.json
          else markdown(summary) + "\n\n" + recovery_markdown(summary["recovery"]))


if __name__ == "__main__":
    sys.exit(main())
