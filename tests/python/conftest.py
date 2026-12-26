import sys
from pathlib import Path

# Keep __pycache__ out of src/, which is zipped into the Lambda package.
sys.dont_write_bytecode = True

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "src" / "ingest_weather"))
