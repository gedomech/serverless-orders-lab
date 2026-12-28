"""Build dist/validate_order.zip reproducibly.

Same source -> byte-identical zip -> same SHA-256. That matters twice in the labs:
  1. Terraform compares source_code_hash: a non-reproducible zip would show a change on every plan.
  2. The nightly drift check rebuilds the zip; a stable hash means "no drift" really means no drift.
So: sorted file order, fixed timestamps, fixed permissions, no __pycache__.

    python scripts/build_lambda.py            # writes dist/validate_order.zip and prints its sha256
"""

from __future__ import annotations

import hashlib
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "app" / "validate_order"
OUT = ROOT / "dist" / "validate_order.zip"
FIXED_TIME = (1980, 1, 1, 0, 0, 0)  # earliest date the zip format allows


def main() -> int:
    OUT.parent.mkdir(exist_ok=True)
    files = sorted(p for p in SRC.rglob("*.py") if "__pycache__" not in p.parts)
    if not files:
        print(f"no sources in {SRC}", file=sys.stderr)
        return 1
    with zipfile.ZipFile(OUT, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for path in files:
            info = zipfile.ZipInfo(str(path.relative_to(SRC)), date_time=FIXED_TIME)
            info.external_attr = 0o644 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            zf.writestr(info, path.read_bytes())
    digest = hashlib.sha256(OUT.read_bytes()).hexdigest()
    (OUT.parent / "validate_order.zip.sha256").write_text(f"{digest}  {OUT.name}\n")
    print(f"{OUT.relative_to(ROOT)} sha256={digest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
