CRYSTAL_VERSIONS ?= 1.20.2 1.21.0

all: spec

spec:
	@set -e; for version in $(CRYSTAL_VERSIONS); do \
		ASDF_CRYSTAL_VERSION=$$version $(MAKE) spec-current; \
	done

spec-current:
	crystal spec --verbose

.PHONY: spec spec-current
