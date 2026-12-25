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

# Second Xcode 26.2 type-check timeout: SessionMessageListView.scrollProbeValue().
p2 = Path("NexusCore/Sources/DSHm/Session/SessionMessageListView.swift")
if p2.exists():
    lines2 = p2.read_text().splitlines(keepends=True)
    s2 = next((i for i, l in enumerate(lines2) if 'return "mid=" + metrics.uuid' in l), None)
    e2 = next((i for i, l in enumerate(lines2) if '";win="' in l and i > (s2 or 0)), None)
    if s2 is None or e2 is None:
        print("WARNING: scrollProbeValue block not found")
    else:
        out2 = lines2[:s2]
        out2.append('        var probeValue: String = "mid=" + metrics.uuid\n')
        for l in lines2[s2+1:e2+1]:
            stripped = l.lstrip()
            if stripped.startswith('//'):
                out2.append('        ' + stripped)
            elif stripped.startswith('+'):
                out2.append('        probeValue += ' + stripped[1:].lstrip())
            else:
                out2.append(l)
        out2.append('        return probeValue\n')
        out2.extend(lines2[e2+1:])
        p2.write_text(''.join(out2))
        print("patched SessionMessageListView scrollProbeValue")
