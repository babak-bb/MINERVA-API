"""Export every map of the COVID-19 Disease Map to module_<id>.xlsx in this folder.

Kept so that the original command still works. minerva_export.py does the work,
and can read any MINERVA server.
"""

import sys

from minerva_export import main

if __name__ == "__main__":
    sys.exit(main(["--out", ".", *sys.argv[1:]]))
