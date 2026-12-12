export COMPONENT := labeler

BINARIES      := $(notdir $(patsubst %/,%,$(wildcard cmd/*/)))
# arm is 32-bit ARM for Raspbian, whose userland is armhf even on a 64-bit Pi.
ARCHITECTURES := amd64 arm64 arm
MAINTAINER    := $(shell git config user.name) <$(shell git config user.email)>
export MAINTAINER

# USB discovery needs cgo, and only on macOS: on Linux the printer appears as a
# character device and nothing extra is required. Cross builds therefore stay
# static, which is what keeps deploying to the Raspberry Pi a copy of one file.
NATIVE_CGO := $(if $(filter Darwin,$(shell uname -s)),1,0)

# The package version. The build stamp after the + makes every package build
# sort after the last one, so installing a newer .deb is always an upgrade.
# Override with: make package VERSION=0.2.0
VERSION         ?= 0.1.0
BUILD_STAMP     := $(shell date -u +%Y%m%d%H%M)
PACKAGE_VERSION ?= $(VERSION)+$(BUILD_STAMP)
export PACKAGE_VERSION

# Debian's names for the Go architectures. Raspbian's armhf targets ARMv6, so
# the 32-bit build does too; it runs on every Pi.
DEB_ARCH_amd64 := amd64
DEB_ARCH_arm64 := arm64
DEB_ARCH_arm   := armhf
GOARM          := 6

BUILD_TIME  := $(shell date +"%Y-%m-%dT%H:%M")
COMMITHASH  := $(shell git rev-parse --verify HEAD 2>/dev/null || echo "unknown")
BUILT_BY    := $(shell whoami)
LINKER_OPTS := -X github.com/borud/labeler/pkg/appinfo.CommitHash=$(COMMITHASH) \
	-X github.com/borud/labeler/pkg/appinfo.BuildTime=$(BUILD_TIME) \
	-X github.com/borud/labeler/pkg/appinfo.TaggedVersion=$(PACKAGE_VERSION) \
	-X github.com/borud/labeler/pkg/appinfo.BuiltBy=$(BUILT_BY)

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
.PHONY: package
.PHONY: package-amd64
.PHONY: package-arm64
.PHONY: package-arm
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
			cd cmd/$$bin && CGO_ENABLED=0 GOOS=linux GOARCH=$$arch GOARM=$(GOARM) go build -ldflags "-s -w $(LINKER_OPTS)" -trimpath -o ../../bin/$$bin-$$arch-linux && cd ../..; \
		done \
	done

frontend: $(ELM_OUTPUT)

$(ELM_OUTPUT): $(FRONTEND_SOURCES)
	@if [ -d web/src ]; then \
		echo "*** frontend" && \
		mkdir -p pkg/web/dist && \
		cp -r web/public/. pkg/web/dist/ && \
		cd web && out=$$(elm make src/Main.elm --optimize --output=../pkg/web/dist/elm.js 2>&1) || \
			{ echo "$$out"; exit 1; }; \
	fi

# The editor's hit testing and drag arithmetic are pure functions precisely so
# they can be checked here rather than by clicking around.
frontend-test:
	@echo "*** $@"
	@cd web && out=$$(elm-test 2>&1) || { echo "$$out"; exit 1; }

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

# One .deb per architecture in dist/. The Pi at a Raspberry Pi wants the armhf one.
package: $(addprefix package-,$(ARCHITECTURES))

package-amd64 package-arm64 package-arm: package-%: build-linux
	@echo "*** packaging $(COMPONENT) $(PACKAGE_VERSION) ($(DEB_ARCH_$*))"
	@mkdir -p dist/stage
	@cp bin/labelerd-$*-linux dist/stage/labelerd
	@DEB_ARCH=$(DEB_ARCH_$*) nfpm pkg --packager deb --config deb/nfpm.yaml --target dist/
	@rm -rf dist/stage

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
