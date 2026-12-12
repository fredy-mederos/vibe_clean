# Vibe Clean: common tasks. `swift test` alone runs the tests too.
# fl-check (the private fredylabs-toolset: on the PATH in Claude Code, from the toolset's clone in a terminal) checks the
# layers, the code's shape and the notes from the sources alone; without it, make test runs only the tests.
FL_CHECK ?= $(shell command -v fl-check 2>/dev/null || echo $(HOME)/Proyectos/dev_tools/fredylabs-toolset/plugins/house/bin/fl-check)

.PHONY: test check strict

test:   ## fl-check, then the unit tests
	@if [ -x "$(FL_CHECK)" ]; then $(FL_CHECK); else echo "fl-check isn't here: only the tests run"; fi
	swift test

check:   ## fl-check alone: layers (Tools/known/layers.json), shape (Tools/known/shape.json) and notes
	$(FL_CHECK)

strict:   ## the package built from nothing with complete concurrency checking, no warning allowed
	$(FL_CHECK) strict
