export COMPONENT := labeler

BINARIES      := $(notdir $(patsubst %/,%,$(wildcard cmd/*/)))
ARCHITECTURES := amd64 arm64
MAINTAINER    := $(shell git config user.name) <$(shell git config user.email)>
export MAINTAINER

# USB discovery needs cgo, and only on macOS: on Linux the printer appears as a
# character device and nothing extra is required. Cross builds therefore stay
# static, which is what keeps deploying to the Raspberry Pi a copy of one file.
NATIVE_CGO := $(if $(filter Darwin,$(shell uname -s)),1,0)

TAG_VERSION := $(shell git describe --tags --abbrev=0 --match "$(COMPONENT)/*" 2>/dev/null || echo "unknown")
BUILD_TIME  := $(shell date +"%Y-%m-%dT%H:%M")
COMMITHASH  := $(shell git rev-parse --verify HEAD 2>/dev/null || echo "unknown")
BUILT_BY    := $(shell whoami)
LINKER_OPTS := -X github.com/borud/labeler/pkg/appinfo.CommitHash=$(COMMITHASH) \
	-X github.com/borud/labeler/pkg/appinfo.BuildTime=$(BUILD_TIME) \
	-X github.com/borud/labeler/pkg/appinfo.TaggedVersion=$(TAG_VERSION) \
	-X github.com/borud/labeler/pkg/appinfo.BuiltBy=$(BUILT_BY)

ifeq ($(PACKAGE_CHANNEL),testing)
  VERSION_FLAG := --testing
else ifeq ($(PACKAGE_CHANNEL),local)
  VERSION_FLAG := --local
else
  VERSION_FLAG :=
endif

ifneq ($(MAKECMDGOALS),install-tools)
  $(if $(shell command -v ver 2>/dev/null),,$(error "ver" not found - run: make install-tools))
endif

# The Elm application is compiled into pkg/web/dist and embedded into the
# binary, so the frontend must be built before any Go build.
# Everything the frontend build consumes. The static files under web/public are
# copied verbatim, so a change to index.html or a stylesheet has to retrigger
# the build just as a change to an .elm file does.
FRONTEND_SOURCES := $(shell find web/src web/public -type f 2>/dev/null)
ELM_OUTPUT       := pkg/web/dist/elm.js

.PHONY: all
.PHONY: build
.PHONY: build-linux
.PHONY: frontend
.PHONY: frontend-clean
.PHONY: frontend-test
.PHONY: test
.PHONY: race-test
.PHONY: cleantest
.PHONY: vet
.PHONY: staticcheck
.PHONY: lint
.PHONY: gosec
.PHONY: count
.PHONY: release
.PHONY: package
.PHONY: package-amd64
.PHONY: package-arm64
.PHONY: local-package
.PHONY: clean
.PHONY: fullclean
.PHONY: install-deps
.PHONY: $(BINARIES)

all: vet lint staticcheck test frontend-test build

build: frontend $(BINARIES)

$(BINARIES):
	@echo "*** building $@"
	@cd cmd/$@ && CGO_ENABLED=$(NATIVE_CGO) go build -ldflags "$(LINKER_OPTS)" -trimpath -o ../../bin/$@

build-linux: frontend
	@for arch in $(ARCHITECTURES); do \
		for bin in $(BINARIES); do \
			echo "*** building $$bin (linux/$$arch)" && \
			cd cmd/$$bin && CGO_ENABLED=0 GOOS=linux GOARCH=$$arch go build -ldflags "$(LINKER_OPTS)" -trimpath -o ../../bin/$$bin-$$arch-linux && cd ../..; \
		done \
	done

frontend: $(ELM_OUTPUT)

$(ELM_OUTPUT): $(FRONTEND_SOURCES)
	@if [ -d web/src ]; then \
		echo "*** frontend" && \
		mkdir -p pkg/web/dist && \
		cp -r web/public/. pkg/web/dist/ && \
		cd web && elm make src/Main.elm --optimize --output=../pkg/web/dist/elm.js; \
	fi

# The editor's hit testing and drag arithmetic are pure functions precisely so
# they can be checked here rather than by clicking around.
frontend-test:
	@echo "*** $@"
	@cd web && elm-test

frontend-clean:
	@echo "*** $@"
	@find pkg/web/dist -mindepth 1 ! -name .gitkeep -delete 2>/dev/null || true

vet:
	@echo "*** $@"
	@go vet ./...

staticcheck:
	@echo "*** $@"
	@staticcheck ./...

lint:
	@echo "*** $@"
	@revive -set_exit_status ./...

gosec:
	@echo "*** scanning for security issues..."
	@gosec -terse -exclude-generated ./...

test:
	@echo "*** $@"
	@go test -timeout 2m ./...

race-test:
	@echo "*** $@"
	@go test -race -timeout 2m ./...

cleantest:
	@echo "*** $@"
	@go clean -testcache

count:
	@gocloc --not-match-d='dist/' .

release:
	ver bump $(COMPONENT)

package-amd64: build-linux
	@export PACKAGE_VERSION=$$(ver version $(VERSION_FLAG) $(COMPONENT)) && \
		export GOARCH=amd64 && \
		echo "*** packaging $(COMPONENT) $$PACKAGE_VERSION ($$GOARCH)" && \
		mkdir -p dist && \
		nfpm pkg --packager deb --config deb/nfpm.yaml --target dist/

package-arm64: build-linux
	@export PACKAGE_VERSION=$$(ver version $(VERSION_FLAG) $(COMPONENT)) && \
		export GOARCH=arm64 && \
		echo "*** packaging $(COMPONENT) $$PACKAGE_VERSION ($$GOARCH)" && \
		mkdir -p dist && \
		nfpm pkg --packager deb --config deb/nfpm.yaml --target dist/

package: package-amd64 package-arm64

local-package:
	@$(MAKE) package PACKAGE_CHANNEL=local

clean: frontend-clean
	@echo "*** cleaning"
	@rm -rf bin
	@rm -rf dist

fullclean: clean cleantest

install-deps:
	@go install github.com/mgechev/revive@latest
	@go install honnef.co/go/tools/cmd/staticcheck@latest
	@go install github.com/securego/gosec/v2/cmd/gosec@latest
	@echo "*** elm and elm-test are also required: brew install elm elm-test"
