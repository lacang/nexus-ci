from pathlib import Path
p = Path("NexusCore/Sources/DSHm/Session/SessionViewModel.swift")
lines = p.read_text().splitlines(keepends=True)
start = next((i for i, l in enumerate(lines) if 'historyFillProbeValue = "state="' in l), None)
end = next((i for i, l in enumerate(lines) if '";fillDoneMs="' in l and i > (start or 0)), None)
if start is None or end is None:
    print("WARNING: historyFillProbeValue block not found")
else:
    out = lines[:start]
    out.append('        var probeValue: String = "state=" + historyFillState.rawValue\n')
    for l in lines[start+1:end+1]:
        stripped = l.lstrip()
        if stripped.startswith('//'):
            out.append('        ' + stripped)
        elif stripped.startswith('+'):
            out.append('        probeValue += ' + stripped[1:].lstrip())
        else:
            out.append(l)
    out.append('        historyFillProbeValue = probeValue\n')
    out.extend(lines[end+1:])
    p.write_text(''.join(out))
    print("patched SessionViewModel historyFillProbeValue")
