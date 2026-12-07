# SPDX-License-Identifier: MIT-0

ifneq (, $(shell which docker))
	ENGINE?=docker
else
	ENGINE?=podman
endif

TAG?=latest

IMAGE_NAME:=ericornelissen/js-re-scan

NODE_MODULES=node_modules
ROOT_DIR:=$(dir $(realpath $(lastword $(MAKEFILE_LIST))))
TEMP_DIR:=.tmp

TOOLING:=$(TEMP_DIR)/.tooling
IMAGES_DIR:=$(TEMP_DIR)/images/$(ENGINE)

SBOM_SPDX_FILE:=sbom-spdx.json
SBOM_SYFT_FILE:=sbom-syft.json
VULN_FILE:=vulns.json

SHELLCHECK_OPTS='--enable=avoid-negated-conditions --enable=avoid-nullary-conditions --enable=check-extra-masked-returns --enable=check-set-e-suppressed --enable=check-unassigned-uppercase --enable=deprecate-which --enable=quote-safe-variables --enable=require-double-brackets --enable=require-double-equals --enable=require-variable-braces --enable=useless-use-of-cat'

.PHONY: default
default: help

.PHONY: audit audit-deprecations audit-deprecations-npm audit-vulnerabilities audit-vulnerabilities-image audit-vulnerabilities-npm
audit: audit-deprecations audit-vulnerabilities ## Audit the project dependencies

audit-deprecations: audit-deprecations-npm ## Audit deprecation warnings

audit-deprecations-npm: $(NODE_MODULES) ## Audit the npm dependencies deprecation warnings
	@npx depreman \
		--errors-only \
		$(if $(ARGS),,--report-unused) \
		$(ARGS)

audit-vulnerabilities: audit-vulnerabilities-image audit-vulnerabilities-npm ## Audit for known vulnerabilities

audit-vulnerabilities-image: $(VULN_FILE) ## Audit the container image for known vulnerabilities

audit-vulnerabilities-npm: $(NODE_MODULES) ## Audit the npm dependencies for known vulnerabilities
	@npx cve-lite . $(ARGS)

.PHONY: build
build: $(IMAGES_DIR)/$(TAG) ## Build the container image

.PHONY: clean
clean: ## Clean the repository
	@git clean -fx \
		$(TEMP_DIR) \
		$(NODE_MODULES) \
		$(SBOM_SPDX_FILE) \
		$(SBOM_SYFT_FILE) \
		$(VULN_FILE)
	@$(ENGINE) rmi --force \
		$(IMAGE_NAME)

.PHONY: format format-js format-md format-sh
format: format-js format-md format-sh ## Format the project

format-js: $(NODE_MODULES) ## Format JavaScript files
	@npx prettier \
		--write \
		--ignore-path .gitignore \
		\
		--arrow-parens always \
		--end-of-line lf \
		--trailing-comma all \
		--use-tabs \
		\
		./scripts/*.js \
		./tests/*.js \
		./eslint.config.js

format-md: $(NODE_MODULES) ## Format MarkDown files
	@npx prettier \
		--write \
		--ignore-path .gitignore \
		\
		./*.md

format-sh: $(TOOLING) ## Format shell scripts
	@shfmt \
		--simplify \
		--write \
		\
		./*.sh

.PHONY: help
help: ## Show this help message
	@printf "Usage: make <command>\n\n"
	@printf "Commands:\n"
	@awk -F ':(.*)## ' '/^[a-zA-Z0-9%\\\/_.-]+:(.*)##/ { \
		printf "  \033[36m%-30s\033[0m %s\n", $$1, $$NF \
	}' $(MAKEFILE_LIST)

.PHONY: init
init: $(NODE_MODULES) ## Initialize the project dependencies

.PHONY: check check-ci check-formatting check-formatting-js check-formatting-md check-formatting-sh check-image check-licenses check-licenses-image check-licenses-npm check-md check-secrets check-sh check-yml
check: check-ci check-formatting check-image check-licenses check-md check-secrets check-sh check-yml ## Lint the project

check-ci: $(TOOLING) ## Check the Continuous Integration configuration files
	@SHELLCHECK_OPTS=$(SHELLCHECK_OPTS) \
		actionlint

check-formatting: check-formatting-js check-formatting-md check-formatting-sh ## Check the formatting

check-formatting-js: $(NODE_MODULES) ## Check the formatting of JavaScript files
	@npx prettier \
		--check \
		--ignore-path .gitignore \
		\
		--arrow-parens always \
		--end-of-line lf \
		--trailing-comma all \
		--use-tabs \
		\
		./scripts/*.js \
		./tests/*.js \
		./eslint.config.js

check-formatting-md: $(NODE_MODULES) ## Check the formatting of MarkDown files
	@npx prettier \
		--check \
		--ignore-path .gitignore \
		\
		./*.md

check-formatting-sh: $(TOOLING) ## Check the formatting of shell scripts
	@shfmt \
		--simplify \
		--diff \
		\
		./*.sh

check-image: $(TOOLING) build ## Check the Containerfile
	@hadolint \
		Containerfile
	@dockle \
		--exit-code 1 --exit-level info \
		--ignore CIS-DI-0005 --ignore CIS-DI-0006 --ignore DKL-DI-0006 \
		$(IMAGE_NAME)

check-licenses: check-licenses-image check-licenses-npm ## Check the dependency licenses

check-licenses-image: $(SBOM_SYFT_FILE) ## Check the container image dependency licenses
	@node scripts/check-licenses.js

check-licenses-npm: $(NODE_MODULES) ## Check the npm dependency licenses
	@npx licensee \
		--errors-only

check-md: $(NODE_MODULES) ## Check the MarkDown files
	@npx markdownlint \
		--dot \
		--ignore-path .gitignore \
		--ignore tests/snapshots \
		--ignore testdata/ \
		.

check-secrets: $(NODE_MODULES) ## Check for leaking secrets
	@npx secretlint \
		"**/*"

check-sh: $(TOOLING) ## Check the shell scripts
	@SHELLCHECK_OPTS=$(SHELLCHECK_OPTS) \
		shellcheck \
		./*.sh

check-yml: $(TOOLING) ## Check the YAML files
	@yamllint \
		-c .yamllint.yml \
		.

.PHONY: reproducible-build
reproducible-build: build ## Check if the container is reproducible
	@TAG=a ENGINE_OPTIONS=--no-cache make build
	@TAG=b ENGINE_OPTIONS=--no-cache make build
	@diffoci diff --semantic \
		docker://$(IMAGE_NAME):a \
		docker://$(IMAGE_NAME):b
	@$(ENGINE) rmi --force $(IMAGE_NAME):a $(IMAGE_NAME):b
	@rm $(IMAGES_DIR)/a $(IMAGES_DIR)/b

.PHONY: sbom
sbom: $(SBOM_SPDX_FILE) $(SBOM_SYFT_FILE) ## Generate a Software Bill Of Materials (SBOM)

.PHONY: test update-test-snapshots
test: TAG=test
test: build $(NODE_MODULES) ## Run the tests
	@CONTAINER_ENGINE=$(ENGINE) \
		node --test \
		--test-timeout=20000 \
		--experimental-test-snapshots \
		'tests/*.test.js'

update-test-snapshots: TAG=test
update-test-snapshots: build $(NODE_MODULES) ## Update the test snapshots
	@CONTAINER_ENGINE=$(ENGINE) \
		node --test \
		--test-timeout=20000 \
		--experimental-test-snapshots \
		--test-update-snapshots \
		'tests/*.test.js'

.PHONY: verify
verify: build check test ## Verify project is in a good state

$(SBOM_SPDX_FILE) $(SBOM_SYFT_FILE): .syft.yml $(TOOLING) $(IMAGES_DIR)/latest
	@syft $(IMAGE_NAME):latest
$(VULN_FILE): .grype.yml $(TOOLING) $(SBOM_SPDX_FILE)
	@grype $(SBOM_SPDX_FILE)

$(NODE_MODULES): .npmrc package*.json
	@npm clean-install \
		--no-audit

$(TEMP_DIR):
	@mkdir $(TEMP_DIR)
$(TOOLING): aqua.yml | $(TEMP_DIR)
ifneq (, $(shell which aqua))
	@aqua install
endif
	@touch $(TOOLING)
$(IMAGES_DIR): | $(TEMP_DIR)
	@mkdir -p $(IMAGES_DIR)
$(IMAGES_DIR)/%: Containerfile entrypoint.sh eslint.config.js package*.json sarif.js | $(IMAGES_DIR)
	@$(ENGINE) build \
		$(ENGINE_OPTIONS) \
		--file Containerfile \
		--tag $(IMAGE_NAME):$(TAG) \
		.
	@touch $(IMAGES_DIR)/$(TAG)
