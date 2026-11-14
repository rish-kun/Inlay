# All build output lives on the internal disk; the repo is on exFAT.
B := $(HOME)/Library/Caches/Snapline-build
APP := $(B)/Snapline.app

.PHONY: app test run install tidy clean perm bench overlaytest editortest snapshot

app:
	bash scripts/build-app.sh

test:
	swift test --scratch-path "$(B)/spm-test" $(if $(FILTER),--filter "$(FILTER)")

run:
	open "$(APP)"

install:
	rm -rf /Applications/Snapline.app
	ditto --noextattr --norsrc "$(APP)" /Applications/Snapline.app

tidy:
	find . -name '._*' -delete

clean:
	rm -rf "$(B)"

# Launched through LaunchServices so macOS checks the app's permission, not the terminal's.
perm:
	open -W --stdout "$(B)/perm.txt" "$(APP)" --args --print-permissions; cat "$(B)/perm.txt"

bench:
	open -W --stdout "$(B)/bench.txt" "$(APP)" --args --bench-capture; cat "$(B)/bench.txt"

overlaytest:
	open -W --stdout "$(B)/overlay.txt" "$(APP)" --args --overlay-selftest; cat "$(B)/overlay.txt"

editortest:
	open -W --stdout "$(B)/editor.txt" "$(APP)" --args --editor-selftest; cat "$(B)/editor.txt"

snapshot:
	open -W --stdout "$(B)/snap.txt" "$(APP)" --args --editor-snapshot "$(B)/editor-snapshot.png" --rect; cat "$(B)/snap.txt"
