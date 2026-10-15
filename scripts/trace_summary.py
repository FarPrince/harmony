#!/usr/bin/env python3
"""Ranks what is expensive in a timeline written by the benchmark (PERF_TRACE=1): per scenario, the slowest frames,
the biggest single events and the totals by name (exclusive time, so nesting does not count twice).
Usage: scripts/trace_summary.py build/trace-*.timeline.json"""
import json, sys, collections

def load(path):
    d = json.load(open(path))
    return d['traceEvents'] if isinstance(d, dict) else d

def analyse(path, top=12):
    ev = load(path)
    names = {}
    for e in ev:
        if e.get('ph') == 'M' and e.get('name') == 'thread_name':
            names[(e['pid'], e['tid'])] = e['args']['name']
    threads = collections.defaultdict(list)
    for e in ev:
        if e.get('ph') in ('B', 'E', 'X'):
            threads[(e['pid'], e['tid'])].append(e)
    print('=' * 100)
    print(path.split('/')[-1])
    for key, es in threads.items():
        tname = names.get(key, str(key))
        if not ('.ui' in tname or '.raster' in tname):
            continue
        es.sort(key=lambda e: (e['ts'], 0 if e['ph'] == 'B' else 1))
        stack, rows = [], []  # row: (name, incl_us, excl_us, depth, ts)
        for e in es:
            if e['ph'] == 'B':
                stack.append([e['name'], e['ts'], 0, len(stack)])
            elif e['ph'] == 'E' and stack:
                n, t0, child, depth = stack.pop()
                incl = e['ts'] - t0
                rows.append((n, incl, incl - child, depth, t0))
                if stack:
                    stack[-1][2] += incl
            elif e['ph'] == 'X':
                rows.append((e['name'], e.get('dur', 0), e.get('dur', 0), len(stack), e['ts']))
        if not rows:
            continue
        print(f'\n-- thread {tname}: {len(rows)} events')
        frames = sorted((r for r in rows if r[0] in ('Frame', 'Animator::BeginFrame', 'GPURasterizer::Draw', 'Rasterizer::DoDraw')), key=lambda r: -r[1])[:4]
        for r in frames:
            print(f'   slow {r[0]}: {r[1]/1000:.1f} ms')
        tot = collections.defaultdict(lambda: [0, 0])
        for n, incl, excl, depth, ts in rows:
            tot[n][0] += excl
            tot[n][1] += 1
        print('   by total exclusive time:')
        for n, (t, c) in sorted(tot.items(), key=lambda kv: -kv[1][0])[:top]:
            print(f'     {t/1000:8.1f} ms  x{c:<5} {n[:90]}')
        print('   biggest single events (inclusive):')
        for n, incl, excl, depth, ts in sorted(rows, key=lambda r: -r[1])[:top]:
            print(f'     {incl/1000:8.1f} ms  (self {excl/1000:6.1f})  {n[:90]}')

for p in sys.argv[1:]:
    analyse(p)
