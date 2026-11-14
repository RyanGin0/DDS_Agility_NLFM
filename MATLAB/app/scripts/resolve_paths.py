from pathlib import Path
import sys
import json

# Resolve junctions/symlinks, including a not-yet-created capture directory.
print(json.dumps([str(Path(p).resolve()) for p in sys.argv[1:]], ensure_ascii=True))
