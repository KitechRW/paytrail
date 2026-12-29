"""Keep every PayTrail PDF renderer single-page by construction."""
from pathlib import Path
import re

expected = {
    "PayTrail/TransactionRecord.swift",
    "PayTrail/Report.swift",
    "PayTrail/BusinessReceipt.swift",
    "PayTrail/BusinessInsights.swift",
}
renderers = {
    str(path): path.read_text(encoding="utf-8")
    for path in Path("PayTrail").rglob("*.swift")
    if "UIGraphicsPDFRenderer(" in path.read_text(encoding="utf-8")
}
assert set(renderers) == expected, (
    f"PDF renderer inventory changed: {set(renderers) ^ expected}"
)
for path, source in renderers.items():
    assert len(re.findall(r"\.beginPage\s*\(", source)) == 1, (
        f"{path} must begin exactly one page"
    )
print("All four PDF layouts contain a single page entry point.")
