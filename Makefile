# make                builds the app, signed for this Mac, and puts it in
#                     /Applications; none is left in dist/ (also: make install)
# make app            only builds it: dist/Live Translate.app
# make install sign   the same, signed with a Developer ID and notarized
# make app sign       (needs build/signing.env: see build/signing.env.example)

NAME      = Live Translate.app
BUNDLE_ID = com.frifox.livetranslate
DEST      = /Applications/$(NAME)
# "sign" is a word added to the goal, not a step of its own.
NOTARIZE  = $(if $(filter sign,$(MAKECMDGOALS)),--notarize)

.DEFAULT_GOAL = install
.PHONY: app install sign can-install

app:
	build/make-app.sh $(NOTARIZE)

# Checked before building, so a refusal doesn't wait for the build.
install: can-install app
	@rm -rf "$(DEST)"
	ditto "dist/$(NAME)" "$(DEST)"
	@rm -rf "dist/$(NAME)"
	@echo "installed $(DEST)"

# Only this app is replaced: another app of the same name (the old Python Live
# Translate) is left alone. A running copy is left to the user to quit.
can-install:
	@if [ -d "$(DEST)" ]; then \
		id=$$(defaults read "$(DEST)/Contents/Info" CFBundleIdentifier 2>/dev/null); \
		if [ "$$id" != "$(BUNDLE_ID)" ]; then \
			echo "$(DEST) is another app ($$id): not replaced. Move it out of Applications first." >&2; \
			exit 1; \
		fi; \
		if pgrep -qf "$(DEST)/Contents/MacOS/"; then \
			echo "Live Translate is running from Applications: quit it first." >&2; \
			exit 1; \
		fi; \
	fi
	@if pgrep -qf "$(CURDIR)/dist/$(NAME)/Contents/MacOS/"; then \
		echo "Live Translate is running from dist: quit it first." >&2; \
		exit 1; \
	fi

sign:
	@$(if $(filter-out sign,$(MAKECMDGOALS)),:,echo "usage: make app sign, or make install sign" >&2; exit 2)
