# All build output lives on the internal disk; the repo is on exFAT.
# Override with INLAY_BUILD_DIR=... (or SNAPLINE_BUILD_DIR=..., its name from before the rename) to
# keep parallel checkouts from sharing one build. The default folder keeps its old name.
B := $(or $(INLAY_BUILD_DIR),$(SNAPLINE_BUILD_DIR),$(HOME)/Library/Caches/Snapline-build)
export INLAY_BUILD_DIR := $(B)
export SNAPLINE_BUILD_DIR := $(B)
APP := $(B)/Inlay.app
SAPP := $(B)/Inlay-selftest.app

.PHONY: app selftest-app test verify run install tidy clean perm bench overlaytest editortest snapshot settingsshot perf cert ocrtest scrolltest flowtest stacktest uxshots demovideo install-cli clitest cli-docs

app:
	bash scripts/build-app.sh

# The self-test hooks below exist only in this separate build. It shares the real app's
# Screen Recording grant, so every target deletes it again right after running.
selftest-app:
	SELFTEST=1 bash scripts/build-app.sh

test:
	swift test --scratch-path "$(B)/spm-test" $(if $(FILTER),--filter "$(FILTER)")

# `make test` with the full log in test.log, and each suite's Swift Testing summary line (plus any
# failing test) in test.txt, for handing over. Fails when the tests do.
verify:
	@mkdir -p "$(B)"; $(MAKE) --no-print-directory test > "$(B)/test.log" 2>&1; status=$$?; \
	grep -E 'Test run with|Test .*(recorded an issue|failed after)' "$(B)/test.log" > "$(B)/test.txt"; \
	[ $$status -eq 0 ] || { grep -E 'error:' "$(B)/test.log" | head -20 >> "$(B)/test.txt"; echo "make test failed (exit $$status)" >> "$(B)/test.txt"; }; \
	cat "$(B)/test.txt"; echo "wrote $(B)/test.txt"; exit $$status

run:
	open "$(APP)"

# Also removes the app from before the rename (Snapline.app); same bundle ID, so permissions carry over.
install: app
	rm -rf /Applications/Snapline.app /Applications/Inlay.app
	ditto --noextattr --norsrc "$(APP)" /Applications/Inlay.app

# Opt-in, after `make install`: links ~/.local/bin/inlay (or DIR=…) to the installed app's CLI.
install-cli:
	@test -x /Applications/Inlay.app/Contents/Helpers/inlay || { echo "No /Applications/Inlay.app with the CLI; run make install first."; exit 1; }
	/Applications/Inlay.app/Contents/Helpers/inlay install --pretty $(if $(DIR),--dir "$(DIR)")

tidy:
	find . -name '._*' -delete

clean:
	rm -rf "$(B)"

# Launched through LaunchServices so macOS checks the app's permission, not the terminal's.
perm: app
	rm -f "$(B)/perm.txt"; open -n -W --stdout "$(B)/perm.txt" "$(APP)" --args --print-permissions; cat "$(B)/perm.txt"

bench: selftest-app
	rm -f "$(B)/bench.txt"; open -n -W --stdout "$(B)/bench.txt" "$(SAPP)" --args --bench-capture; cat "$(B)/bench.txt"; rm -rf "$(SAPP)"

overlaytest: selftest-app
	rm -f "$(B)/overlay.txt"; open -n -W --stdout "$(B)/overlay.txt" "$(SAPP)" --args --overlay-selftest; cat "$(B)/overlay.txt"; rm -rf "$(SAPP)"

editortest: selftest-app
	rm -f "$(B)/editor.txt"; open -n -W --stdout "$(B)/editor.txt" "$(SAPP)" --args --editor-selftest; cat "$(B)/editor.txt"; rm -rf "$(SAPP)"

snapshot: selftest-app
	rm -f "$(B)/snap.txt"; open -n -W --stdout "$(B)/snap.txt" "$(SAPP)" --args --editor-snapshot --rect; cat "$(B)/snap.txt"; rm -rf "$(SAPP)"

scrolltest: selftest-app
	rm -f "$(B)/scroll.txt"; open -n -W --stdout "$(B)/scroll.txt" "$(SAPP)" --args --scroll-selftest; cat "$(B)/scroll.txt"; rm -rf "$(SAPP)"

# The timeline goes to flow.txt, the file handed over with each round's artefacts.
flowtest: selftest-app
	rm -f "$(B)/flow.txt"; open -n -W --stdout "$(B)/flow.txt" "$(SAPP)" --args --flow-selftest; cat "$(B)/flow.txt"; echo "wrote $(B)/flow.txt"; rm -rf "$(SAPP)"

# A stack of cards on the real run loop, clicked everywhere (front, peeks, fanned, hover buttons,
# mid-animation, double and rapid clicks, across a new capture). A crash ends it before the summary.
stacktest: selftest-app
	rm -f "$(B)/stack.txt"; open -n -W --stdout "$(B)/stack.txt" $(if $(ZOMBIES),--env NSZombieEnabled=YES) "$(SAPP)" --args --stack-selftest; cat "$(B)/stack.txt"; rm -rf "$(SAPP)"

# UI screenshots from drawn mock images only (never real screen content), for design review.
# `make uxshots ONLY=toast` takes just the toast's.
uxshots: selftest-app
	open -n -W "$(SAPP)" --args --ux-snapshots $(if $(ONLY),--only $(ONLY)); cat "$(B)/ux/ux.txt"; rm -rf "$(SAPP)"

# The landing page's product video (light and dark), its posters and the annotated stills: the real
# editor marked up by a scripted pointer on a drawn mock page, recorded from Inlay's own windows only
# (needs the screen unlocked). Copied into site/assets only when the run says `RESULT ok` and every
# output checks out (see scripts/demo-assets.sh); otherwise nothing there changes and make fails.
# ONLY=light|dark records one appearance; DEMO_FAIL=writer|stream|filter breaks the recording on purpose.
demovideo: selftest-app
	rm -rf "$(B)/demo" "$(B)/demo-run.txt"; open -n -W --stdout "$(B)/demo-run.txt" "$(SAPP)" --args --demo-video --out "$(B)/demo" \
		$(if $(ONLY),--only $(ONLY)) $(if $(DEMO_FAIL),--demo-fail $(DEMO_FAIL)); status=$$?; \
	cat "$(B)/demo-run.txt" 2>/dev/null; rm -rf "$(SAPP)"; \
	[ $$status -eq 0 ] || { echo "demovideo: the self-test app didn't run (open exited $$status)"; exit 1; }; \
	bash scripts/demo-assets.sh "$(B)/demo" site/assets $(ONLY)

ocrtest: selftest-app
	rm -f "$(B)/ocr.txt"; open -n -W --stdout "$(B)/ocr.txt" "$(SAPP)" --args --ocr-selftest; cat "$(B)/ocr.txt"; rm -rf "$(SAPP)"

settingsshot: selftest-app
	rm -f "$(B)/settings.txt"; open -n -W --stdout "$(B)/settings.txt" "$(SAPP)" --args --settings-snapshot; cat "$(B)/settings.txt"; rm -rf "$(SAPP)"

perf:
	bash scripts/perf-check.sh

# The CLI end to end against the self-test app on its own socket (needs the screen unlocked):
# describe, install into a temp folder, an area capture, an annotation, an export, a preview.
clitest: selftest-app
	bash scripts/cli-e2e.sh "$(SAPP)" > "$(B)/cli.txt"; status=$$?; cat "$(B)/cli.txt"; rm -rf "$(SAPP)"; exit $$status

# Regenerates docs/agents/inlay-commands.json from the CLI's own describe (a test fails if it drifts).
CLIFLAGS := -c release --scratch-path "$(B)/spm" -Xswiftc -Osize -Xlinker -dead_strip
cli-docs:
	swift build $(CLIFLAGS) --product InlayCLI
	"$$(swift build $(CLIFLAGS) --show-bin-path)/InlayCLI" describe --pretty > "$(B)/inlay-commands.json"
	mv "$(B)/inlay-commands.json" docs/agents/inlay-commands.json

cert:
	bash scripts/make-cert.sh
