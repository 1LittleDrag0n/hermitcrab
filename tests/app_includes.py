"""Prints the folders the app adds with its default ticks, one per line."""
from hermitcrab.job import compute_selection
from hermitcrab.scanner import Scanner

result = Scanner("migrate").run()
print("\n".join(sorted(compute_selection(result, {}).includes)))
