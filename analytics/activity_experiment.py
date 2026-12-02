"""Offline experiment, synthetic data only. No DB, API, MQTT or personal data."""
import argparse
import csv
import json
import platform
import statistics
import subprocess
import time
from pathlib import Path

import numpy as np
import sklearn
from sklearn.ensemble import IsolationForest

SEEDS = (17, 42, 91)
HOMES = ('synthetic_a', 'synthetic_b')
METHODS = ('cpp_quantiles', 'isolation_forest')


def generate(seed):
    rng = np.random.default_rng(seed)
    rows = []
    for home in HOMES:
        for day in range(28):
            scale = rng.uniform(.85, 1.15)
            for hour in range(24):
                active = (7 <= hour < 22) if home == HOMES[0] else (9 <= hour < 23)
                mean = (5 if home == HOMES[0] else 9) if active else .25
                count = int(rng.poisson(mean * scale))
                scenario = 'normal'
                if day >= 21:
                    u = rng.random()
                    if u < .04:
                        scenario, count = 'unknown', 0
                    elif u < .20:
                        if not active:
                            scenario, count = 'night_activity', int(rng.integers(4, 10))
                        else:
                            scenario = str(rng.choice(['low_activity', 'high_activity', 'long_gap']))
                            if scenario == 'low_activity':
                                count = int(rng.integers(0, 2))
                            elif scenario == 'high_activity':
                                count += int(rng.integers(6, 12))
                            else:
                                count = max(3, count)
                offsets = sorted(rng.choice(600 if scenario == 'long_gap' else 3600,
                                            size=count, replace=False).tolist())
                rows.append(dict(seed=seed, home=home, day=day, hour_utc=hour,
                                 split='train' if day < 14 else 'calibration' if day < 21 else 'test',
                                 scenario=scenario, offsets=offsets))
    return rows


def bridge(executable, mode, lines):
    raw = subprocess.run([str(executable), mode], input='\n'.join(lines)+'\n',
                         text=True, capture_output=True, check=True, timeout=60)
    values = [line.split() for line in raw.stdout.splitlines()]
    assert len(values) == len(lines)
    return values


def extract(executable, rows):
    values = bridge(executable, 'features', [
        ' '.join(map(str, [len(r['offsets']), *r['offsets']])) for r in rows])
    for r, value in zip(rows, values, strict=True):
        count, gap = map(int, value)
        offsets = r['offsets']
        assert (count, gap) == (len(offsets), max(b-a for a, b in zip([0, *offsets], [*offsets, 3600])))
        r['features'] = None if r['scenario'] == 'unknown' else (count, gap)


def confusion(pairs):
    tp = sum(y and p for y, p in pairs)
    fp = sum(not y and p for y, p in pairs)
    tn = sum(not y and not p for y, p in pairs)
    fn = sum(y and not p for y, p in pairs)
    def ratio(a, b):
        return a/b if b else None
    return dict(tp=tp, fp=fp, tn=tn, fn=fn, precision=ratio(tp, tp+fp),
                recall=ratio(tp, tp+fn), f1=ratio(2*tp, 2*tp+fp+fn), fpr=ratio(fp, fp+tn))


def evaluate(executable, rows, seed):
    lines, records = [], []
    for home in HOMES:
        for hour in range(24):
            group = [r for r in rows if r['home'] == home and r['hour_utc'] == hour]
            train = [r for r in group if r['split'] == 'train']
            test = [r for r in group if r['split'] != 'train']
            assert len(train) == len(test) == 14
            assert max(r['day'] for r in train) < min(r['day'] for r in test)
            assert all(r['scenario'] == 'normal' and r['features'] is not None for r in train)
            earlier = [r['features'] for r in train]
            model = IsolationForest(n_estimators=64, contamination=.1, max_samples='auto',
                                    random_state=seed, n_jobs=1)
            t = time.perf_counter_ns()
            model.fit(np.asarray(earlier, dtype=float))
            fit_ns = time.perf_counter_ns() - t
            valid = [r for r in test if r['features'] is not None]
            t = time.perf_counter_ns()
            predicted = model.predict([r['features'] for r in valid])
            predict_ns = (time.perf_counter_ns() - t) / len(valid)
            answers = iter(predicted)
            for index, row in enumerate(test):
                complete = row['features'] is not None
                count, gap = row['features'] if complete else (0, 3600)
                lines.append(' '.join(map(str, [int(complete), count, gap, len(earlier),
                                                *(v for pair in earlier for v in pair)])))
                pred = ('anomaly' if next(answers) == -1 else 'normal') if complete else 'unknown'
                record = {k: v for k, v in row.items() if k not in ('offsets', 'features')}
                records.append(dict(record, count=count if complete else None,
                                    gap_seconds=gap if complete else None, isolation_forest=pred,
                                    if_fit_ns=fit_ns if index == 0 else None,
                                    if_predict_batch_ns_per_window=predict_ns if complete else None))
    for record, values in zip(records, bridge(executable, 'assess', lines), strict=True):
        status, reason, low, high, gap_high, ns = values
        assert (status == 'unknown') == (record['isolation_forest'] == 'unknown')
        assert status in ('normal', 'anomaly', 'unknown')
        record.update(cpp_quantiles=status, cpp_reason=reason, cpp_count_low=int(low),
                      cpp_count_high=int(high), cpp_gap_high=int(gap_high), cpp_fit_predict_ns=int(ns))
    return records


def metrics(records):
    output = []
    for seed in SEEDS:
        seed_rows = [r for r in records if r['seed'] == seed]
        for split in ('calibration', 'test'):
            rows = [r for r in seed_rows if r['split'] == split]
            valid = [r for r in rows if r['scenario'] != 'unknown']
            for method in METHODS:
                m = confusion([(r['scenario'] != 'normal', r[method] == 'anomaly') for r in valid])
                m.update(seed=seed, split=split, method=method, evaluated=len(valid),
                         unknown=len(rows)-len(valid), detected_delay_windows=1 if m['tp'] else None)
                m['mean_fit_predict_ns'] = statistics.mean(r['cpp_fit_predict_ns'] for r in valid) if method == METHODS[0] else None
                m['mean_fit_ns'] = statistics.mean(r['if_fit_ns'] for r in seed_rows if r['if_fit_ns'] is not None) if method == METHODS[1] else None
                m['mean_predict_batch_ns_per_window'] = statistics.mean(r['if_predict_batch_ns_per_window'] for r in valid) if method == METHODS[1] else None
                output.append(m)
    return output


def write_csv(path, rows):
    with path.open('w', encoding='utf-8', newline='') as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--bridge', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    args = parser.parse_args()
    exe = args.bridge.resolve(strict=True)
    args.output.mkdir(parents=True, exist_ok=True)
    assert confusion([(True, True), (False, True), (False, False), (True, False)])['f1'] == .5
    assert confusion([(False, False)])['precision'] is None
    assert bridge(exe, 'features', ['0', '3 0 1200 2400']) == [['0', '3600'], ['3', '1200']]
    assert bridge(exe, 'assess', ['1 1 3500 7 ' + '5 600 '*7])[0][:5] == ['anomaly', 'low_activity', '4', '6', '900']
    records, dataset = [], []
    for seed in SEEDS:
        rows = generate(seed)
        assert rows == generate(seed)
        extract(exe, rows)
        first = evaluate(exe, rows, seed)
        second = evaluate(exe, rows, seed)
        def stable(items):
            return [{k: v for k, v in r.items() if '_ns' not in k} for r in items]
        assert stable(first) == stable(second)
        records.extend(first)
        for row in rows:
            dataset.append(dict(row, offsets=json.dumps(row['offsets']), features=json.dumps(row['features'])))
    results = metrics(records)
    summary = []
    for method in METHODS:
        for key in ('precision', 'recall', 'f1', 'fpr'):
            values = [r[key] for r in results if r['method'] == method and r['split'] == 'test' and r[key] is not None]
            summary.append(dict(method=method, metric=key, seeds=len(values),
                                mean=statistics.mean(values) if values else None,
                                sd=statistics.stdev(values) if len(values)>1 else None))
    for name, rows in [('dataset', dataset), ('predictions', records), ('metrics', results), ('summary', summary)]:
        write_csv(args.output/(name+'.csv'), rows)
    (args.output/'environment.json').write_text(json.dumps(dict(python=platform.python_version(),
        platform=platform.platform(), numpy=np.__version__, sklearn=sklearn.__version__, seeds=SEEDS), indent=2), encoding='utf-8')
    report = ['# Wyniki eksperymentu — dane syntetyczne', '',
              '| Metoda | Metryka | Średnia | SD |', '|---|---|---:|---:|']
    for row in summary:
        def fmt(x):
            return 'n/a' if x is None else f'{x:.4f}'
        report.append(f"| {row['method']} | {row['metric']} | {fmt(row['mean'])} | {fmt(row['sd'])} |")
    report += ['', 'Opóźnienie: jedno okno dla TP; FN raportowane osobno.',
               'C++: łączne przeliczenie kwantyli i ocena. IF: fit i średni czas predykcji w batchu.',
               'Kalibracja kontrolna bez strojenia. To nie badanie kliniczne.']
    (args.output/'report.md').write_text('\n'.join(report)+'\n', encoding='utf-8')
    print('\n'.join(report))
    print(f'[EXPERIMENT] PASS: {len(dataset)} synthetic windows, {len(records)} evaluation windows; reproducible predictions')


if __name__ == '__main__':
    main()
