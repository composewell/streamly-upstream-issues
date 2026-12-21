"""Print the program size (terms) before liberate case, before and after the
first SpecConstr pass, and after Tidy Core, from the -dshow-passes output
given as argument. Prints "-" for a pass that did not run."""
import re
import sys

text = open(sys.argv[1]).read()
sizes = [(name.strip(), int(n.replace(",", ""))) for name, n in re.findall(
    r"Result size of ([^\n=]*?)\s*=\s*\{terms: ([0-9,]+)", text)]
names = [n for n, _ in sizes]


def first(prefix):
    return next(i for i, n in enumerate(names) if n.startswith(prefix))


lc = "-"
if any(n.startswith("Liberate case") for n in names):
    lc = sizes[first("Liberate case") - 1][1]
tidy = [s for n, s in sizes if n.startswith("Tidy Core")][-1]
if any(n.startswith("SpecConstr") for n in names):
    spec = first("SpecConstr")
    print(lc, sizes[spec - 1][1], sizes[spec][1], tidy)
else:
    print(lc, "-", "-", tidy)
