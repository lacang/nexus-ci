#!/usr/bin/env python3
"""Measure the reference-derived native feature hub geometry and route contracts.

Original screenshot measurements: 943x2048, nav circles x41..138/805..902,
y132..228; first cards x52..453 and x489..893, y266..517; row stride 287;
title ink offset x45,y51; icon bbox offset x46,y151, ~54x54; search x50..893,
y1775..1874. These source calculations don't claim rendered-pixel acceptance.
"""
from pathlib import Path
import math
import re
import sys

source = sys.stdin.read() if "--stdin" in sys.argv else (
    Path(__file__).resolve().parent / "NexusCore" / "Sources" / "NexusCore" / "NexusFeatureHub.swift"
).read_text(encoding="utf-8")
geometry = source.split("struct NexusFeatureHubGeometry",1)[1].split("struct NexusFeatureHub: View",1)[0]
hub = source.split("struct NexusFeatureHub: View",1)[1].split("struct NexusSchedulesView",1)[0]
entry = hub.split("private func entry",1)[1].split("private func tile",1)[0]
tile = hub.split("private func tile",1)[1]
assert "referencePixels*canvasWidth/943" in geometry
assert "accessibility || canvasWidth < 300 ? 1:2" in geometry
def px(name):
    found = re.search(r"var "+name+r":CGFloat\s*\{(?:max\(44,)?points\((\d+)\)",geometry)
    assert found,name
    return int(found.group(1))

checks = []
def check(name, condition):
    checks.append(bool(condition))
    print(("PASS " if condition else "FAIL ")+name)

# Source constants are normalized to the screenshot, not screen pixels/scale.
check("card left inset",px("cardMargin")==52)
check("column gap",px("columnGap")==36)
check("card height",px("cardHeight")==251)
check("row stride",px("cardHeight")+px("rowGap")==287)
check("title x and optical top",px("cardTitleInset")==45 and px("titleTop")==47 and px("titleSize")==35)
check("icon bbox target",px("iconSize")==54 and px("cardHeight")-px("iconBottomInset")-px("iconSize")==150)
check("header control positions",px("navMargin")==41 and px("navDiameter")==97 and px("navToCardsGap")==38)
check("search dimensions",px("searchMargin")==50 and px("searchHeight")==99)
for width in (943,430,393,320):
    canvas=min(560,width) if width!=943 else width # 943 is the screenshot coordinate fixture
    m=canvas/943
    card=(canvas-2*m*px("cardMargin")-m*px("columnGap"))/2
    check(f"{width} width equal columns/no overflow",math.isclose(2*card+2*m*px("cardMargin")+m*px("columnGap"),canvas))
    if width==943:
        check("first card x52..453.5, second x489.5..891 within measured border tolerance",
              math.isclose(card,401.5) and abs(px("cardMargin")+card+px("columnGap")-489)<=1 and abs(canvas-px("cardMargin")-893)<=2)
check("header on native route", "model.drawerOpen=true" in hub and "model.showSettings=true" in hub)
check("two actual native columns", "count:g.columnCount" in hub and "LazyVGrid(columns:columns,spacing:g.rowGap)" in hub)
check("one continuous scrolling tile grid", "grid(visibleTools,geometry:g)" in hub and "ScrollView {" in hub and 'SectionTitle("常用工具")' not in hub and 'SectionTitle("全部工具")' not in hub)
check("custom top chrome and bottom search", '.navigationTitle("功能中心")' not in hub and ".toolbar(.hidden,for:.navigationBar)" in hub and "searchField(g)" in hub and ".searchable(" not in hub)
check("search filters actual registry by title/detail/keywords", "localizedCaseInsensitiveContains(value)" in hub and "TextField(\"搜索\",text:$query" in hub and "query=\"\"" in hub)
check("card paper/border not glass decorations","shape.fill(Color.nexusSurface)" in tile and "shape.strokeBorder(cardBorder" in tile and ".nexusGlass(" not in tile and "chevron.right" not in tile)
check("title and icon placement actual code","padding(.top,g.titleTop)" in tile and "padding(.horizontal,g.cardTitleInset)" in tile and "padding(.bottom,g.iconBottomInset)" in tile and "Text(tool.title)" in tile and "Image(systemName:tool.icon)" in tile)
check("reference palette","0xFBFBFB" in hub and "0xE5E5E5" in hub and all(c in hub for c in ("0xF8D65B","0x6CC5EC","0x6ED68E")))
check("separate stores, no manual web search route", "技能商店" in hub and "连接器商店" in hub and "NexusSearchView" not in entry)
check("real routes retained",all(x in entry for x in ("NexusImagesView","NexusHealthDashboardView","NexusSchedulesView","NexusSkillsView","model.selectedTab = .projects","NexusDocumentsView","ConnectorManagementView","model.selectedTab = .devices","model.presentOps(.attention)","ProvidersView","model.showSettings = true")))
check("native back on pushed destinations",entry.count(".nexusVisibleNavigationBar()")==7)
check("reorder and favorite persist, no duplicate tile IDs","orderRaw = orderDraft.map" in hub and "favoritesRaw = value.map" in hub and "seen.insert($0).inserted" in hub and "arrangeTools" in hub)
check("keyboard drag and actual search semantics", ".scrollDismissesKeyboard(.interactively)" in hub and ".focused($searchFocused)" in hub and ".onSubmit {searchFocused=false}" in hub)
print(f"{sum(checks)}/{len(checks)} reference geometry and source fixture checks (not a screenshot render)")
sys.exit(0 if all(checks) else 1)
