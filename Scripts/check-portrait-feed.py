"""Run with Python 3.10+. --parse also requires tree-sitter and tree-sitter-swift."""
import argparse
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
args = argparse.ArgumentParser()
args.add_argument("--parse", action="store_true", help="parse both SDK branches, Debug and Release")
parse = args.parse_args().parse
if parse:
    import tree_sitter_swift
    from tree_sitter import Language, Parser
    parser = Parser(Language(tree_sitter_swift.language()))

project = (root / "bili.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
errors = []
for key, value, count in [
    ("CURRENT_PROJECT_VERSION", "1375", 6), ("MARKETING_VERSION", "2.3.2", 6),
    ("SWIFT_VERSION", "5.0", 6), ("SWIFT_STRICT_CONCURRENCY", "complete", 6),
    ("IPHONEOS_DEPLOYMENT_TARGET", "26.1", 6),
    ("SWIFT_DEFAULT_ACTOR_ISOLATION", "MainActor", 2),
    ("SWIFT_DEFAULT_ACTOR_ISOLATION", "nonisolated", 4),
]:
    values = re.findall(rf"^\s*{key}\s*=\s*(\S+);", project, re.M)
    print(f"{key}={value} {values.count(value)}/{count}")
    if len(values) != 6 or values.count(value) != count:
        errors.append(key)

sdk_api = re.compile(
    r"[@#]available\(iOS 27\b|UIVerticalBarBehavior|preferredVerticalBarBehavior|setNeedsUpdateOfVerticalBarConfiguration"
    r"|\.toolbarVerticalBehavior\b|\.presentationPlacement\b|\.preferredPlacement\b"
    r"|UISheetPresentationController\.Placement|\.toolbarVisibility\([^\n]*for:\s*\.statusBar"
)
focus = set("""
RootTabView AppDependencies DailyPicksViewModel MineSettingsViews MineView LibraryStore
LibraryStore+AppearanceAndLayout LibraryStore+HistoryAndAccount LibraryStore+Keys LibraryStore+Persistence
PortraitFeedSession PortraitFeedCandidatePolicy PortraitWatchedVideoStore WatchedPlaybackTracker
VideoDetailViewModel VideoDetailViewModel+PortraitFeed PlayerStateViewModel
PlayerStateViewModel+PeriodicRefreshAndPiP PlayerStateViewModel+SeekingAndRecovery
PortraitWatchedVideoStoreTests WatchedPlaybackTrackerTests PortraitFeedContinuationTests
PortraitPlaybackModeTests MineSearchCatalogTests
""".split())


def preprocess(text, sdk, debug):
    result, stack = [], [True]
    for line in text.splitlines():
        token = line.strip()
        if token.startswith("#if "):
            active = {"HAS_IOS27_SDK": sdk, "DEBUG": debug, "!DEBUG": not debug,
                      "targetEnvironment(simulator)": debug}[token[4:]]
            stack.append(stack[-1] and active)
        elif token == "#else":
            stack[-1] = stack[-2] and not stack[-1]
        elif token == "#endif":
            stack.pop()
        elif stack[-1]:
            result.append(line)
            continue
        result.append("")
    if len(stack) != 1:
        raise ValueError("unbalanced conditional compilation")
    return "\n".join(result) + "\n"


def syntax(path, text):
    if parse:
        tree = parser.parse(text.encode())
        if tree.root_node.has_error:
            nodes = [tree.root_node]
            while nodes:
                node = nodes.pop()
                if node.is_error or node.is_missing:
                    errors.append(f"{path.name}:{node.start_point.row + 1} {node.type}")
                    break
                nodes.extend(c for c in node.children if c.has_error)
        return
    stripped = re.sub(r'//[^\n]*|/\*.*?\*/|""".*?"""|#".*?"#|"(?:\\.|[^"\\])*"', "", text, flags=re.S)
    stack = []
    for ch in re.findall(r"[][(){}]", stripped):
        if ch in "([{":
            stack.append(ch)
        elif not stack or stack.pop() != {")": "(", "]": "[", "}": "{"}[ch]:
            errors.append(f"{path.name}: unmatched {ch}")
            return
    if stack:
        errors.append(f"{path.name}: missing closing delimiter")


paths = list((root / "bili/Sources").rglob("*.swift"))
counts = {"haptics": 0, "bottom/all": 0, "unguarded SDK27": 0}
checks = 0
for path in paths + list((root / "biliTests").rglob("*.swift")):
    text = path.read_text(encoding="utf-8")
    is_test = "biliTests" in path.parts
    if not is_test:
        if path.name != "PerformanceServices.swift" and re.search(r"FeedbackGenerator|\.sensoryFeedback", text):
            counts["haptics"] += 1
            errors.append(str(path))
        for body in re.findall(r"preferredScreenEdgesDeferringSystemGestures[^{]*\{([^}]*)", text):
            if re.search(r"\.(bottom|all)\b", body):
                counts["bottom/all"] += 1
                errors.append(str(path))
    selected = path.stem in focus or "HAS_IOS27_SDK" in text
    for debug in (True, False):
        if is_test and not debug:
            continue
        base = preprocess(text, False, debug)
        if not is_test and sdk_api.search(base):
            counts["unguarded SDK27"] += 1
            errors.append(f"{path.name}: {sdk_api.search(base).group()}")
        if selected:
            syntax(path, base)
            syntax(path, preprocess(text, True, debug))
            checks += 2
    focus.discard(path.stem)
errors.extend(sorted(focus))
print(f"Sources={len(paths)}", *(f"{key}={value}" for key, value in counts.items()))
print(f"{'tree-sitter' if parse else 'delimiter'} configurations={checks}, errors={len(errors)}")
if errors:
    raise SystemExit("\n".join(errors))
print("PASS")
