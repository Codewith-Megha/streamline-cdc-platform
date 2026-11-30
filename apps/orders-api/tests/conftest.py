import sys
from pathlib import Path

# Make `import orders_api` work without installing the package.
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))
