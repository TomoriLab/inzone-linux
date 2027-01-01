.DEFAULT_GOAL := all

SWIFT ?= swift
SWIFTC ?= $(if $(findstring /,$(SWIFT)),$(shell dirname -- "$(SWIFT)")/swiftc,swiftc)
SWIFT_FLAGS ?=
SWIFT_CONFIGURATION ?= release
SWIFT_BINARY ?= $(CURDIR)/.build/$(SWIFT_CONFIGURATION)/inzone-profile
SWIFT_CTL_BINARY ?= $(CURDIR)/.build/$(SWIFT_CONFIGURATION)/inzonectl
SWIFT_TOOLS_BINARY ?= $(CURDIR)/.build/$(SWIFT_CONFIGURATION)/inzone-tools
SWIFT_SERVICE_BINARY ?= $(CURDIR)/.build/$(SWIFT_CONFIGURATION)/inzone-service
INSTALL_HOME ?= $(HOME)
FETCH_FLAGS ?=
CMAKE ?= cmake
GUI_BUILD_DIRECTORY ?= $(CURDIR)/build/gui
GUI_CMAKE_FLAGS ?=
DEB_BUILD_DIRECTORY ?= $(CURDIR)/build/debian
DEB_CMAKE_FLAGS ?=

# Swift must use its own Clang and linker instead of inherited C build overrides.
SWIFT_ENV = env -u CC -u CXX -u LD -u AR -u CFLAGS -u CXXFLAGS -u LDFLAGS SWIFTC="$(SWIFTC)" \
	INZONE_SWIFT_RESOURCES="$$("$(SWIFTC)" -print-target-info | sed -n 's/.*"runtimeResourcePath"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
GUI_ENV = $(SWIFT_ENV) PATH="$(if $(findstring /,$(SWIFTC)),$(shell dirname -- "$(SWIFTC)"):)$(PATH)"

.PHONY: all sync fetch assets native-build swift-build swift-test build install check test help check-user gui-configure gui-build gui-test gui-wayland-test gui-install deb

all: install

check-user:
	@if [ "$$(id -u)" -eq 0 ]; then \
		printf '%s\n' 'Run make as the desktop user; only the install step uses sudo.' >&2; \
		exit 1; \
	fi

sync: check-user
	$(SWIFT_ENV) "$(SWIFT)" package resolve $(SWIFT_FLAGS)

fetch: swift-build
	"$(SWIFT_TOOLS_BINARY)" fetch --repository "$(CURDIR)" $(FETCH_FLAGS) --download-only

assets: swift-build
	"$(SWIFT_TOOLS_BINARY)" fetch --repository "$(CURDIR)" $(FETCH_FLAGS)

native-build: check-user
	$(MAKE) -C native SWIFTC="$(SWIFTC)"

swift-build: check-user
	$(SWIFT_ENV) "$(SWIFT)" build -c "$(SWIFT_CONFIGURATION)" --static-swift-stdlib $(SWIFT_FLAGS)
	@test -x "$(SWIFT_BINARY)" || { printf '%s\n' 'The built executable was not found; set SWIFT_BINARY for custom output paths.' >&2; exit 1; }
	@test -x "$(SWIFT_CTL_BINARY)" || { printf '%s\n' 'Missing inzonectl. Set SWIFT_CTL_BINARY for custom output paths.' >&2; exit 1; }
	@test -x "$(SWIFT_SERVICE_BINARY)" || { printf '%s\n' 'Missing inzone-service. Set SWIFT_SERVICE_BINARY for custom output paths.' >&2; exit 1; }
	@test -x "$(SWIFT_TOOLS_BINARY)" || { printf '%s\n' 'The built tools executable was not found; set SWIFT_TOOLS_BINARY for custom output paths.' >&2; exit 1; }

swift-test: native-build
	$(SWIFT_ENV) "$(SWIFT)" test $(SWIFT_FLAGS)

build: assets native-build swift-build

install: build
	@test -d "$(INSTALL_HOME)" || { printf '%s\n' 'INSTALL_HOME must be an existing desktop user home directory.' >&2; exit 1; }
	"$(SWIFT_TOOLS_BINARY)" install-all --home "$(INSTALL_HOME)" --repository "$(CURDIR)" --binary "$(SWIFT_BINARY)" --tools-binary "$(SWIFT_TOOLS_BINARY)" --service-binary "$(SWIFT_SERVICE_BINARY)" --ctl-binary "$(SWIFT_CTL_BINARY)"

check: build
	INZONE_TEST_BINARY="$(SWIFT_BINARY)" $(SWIFT_ENV) "$(SWIFT)" test $(SWIFT_FLAGS)

test: check

gui-configure: check-user
	$(GUI_ENV) "$(CMAKE)" -S "$(CURDIR)" -B "$(GUI_BUILD_DIRECTORY)" -G Ninja \
		-DCMAKE_BUILD_TYPE=Release -DCMAKE_Swift_COMPILER="$(SWIFTC)" \
		-DCMAKE_INSTALL_PREFIX="$(INSTALL_HOME)/.local" $(GUI_CMAKE_FLAGS)

gui-build: gui-configure
	$(GUI_ENV) "$(CMAKE)" --build "$(GUI_BUILD_DIRECTORY)"

gui-test: gui-build
	ctest --test-dir "$(GUI_BUILD_DIRECTORY)" --output-on-failure

gui-wayland-test:
	$(MAKE) gui-build GUI_CMAKE_FLAGS="$(GUI_CMAKE_FLAGS) -DINZONE_WAYLAND_TESTS=ON"
	ctest --test-dir "$(GUI_BUILD_DIRECTORY)" --output-on-failure -L wayland

gui-install: gui-build
	@for tool in inzonectl inzone-profile inzone-tools inzone-service; do \
		test -x "$(INSTALL_HOME)/.local/bin/$$tool" || { printf '%s\n' 'Run make install before make gui-install.' >&2; exit 1; }; \
	done
	@test -f "$(INSTALL_HOME)/.local/share/dbus-1/services/dev.zeroday0619.service" && \
		test -f "$(INSTALL_HOME)/.local/share/systemd/user/inzone-control.service" && \
		cmp -s configs/control-api-version "$(INSTALL_HOME)/.local/share/inzone-linux/setup/configs/control-api-version" || \
		{ printf '%s\n' 'Run make install before make gui-install to update the base service.' >&2; exit 1; }
	"$(CMAKE)" --install "$(GUI_BUILD_DIRECTORY)"

deb: check-user
	$(GUI_ENV) "$(CMAKE)" -S "$(CURDIR)" -B "$(DEB_BUILD_DIRECTORY)" -G Ninja \
		-DCMAKE_BUILD_TYPE=Release -DCMAKE_Swift_COMPILER="$(SWIFTC)" \
		-DCMAKE_INSTALL_PREFIX=/usr -DINZONE_DEBIAN_PACKAGE=ON $(DEB_CMAKE_FLAGS)
	$(GUI_ENV) "$(CMAKE)" --build "$(DEB_BUILD_DIRECTORY)"
	cd "$(DEB_BUILD_DIRECTORY)" && cpack -G DEB

help:
	@printf '%s\n' \
		'make / make install  Download assets, build Swift, and install the CLI, service, DSP, and configs.' \
		'make sync            Resolve the Swift package dependencies.' \
		'make fetch           Download and verify the pinned installer only.' \
		'make assets          Download and extract the required runtime assets.' \
		'make native-build    Build the LADSPA DSP plugin with Embedded Swift.' \
		'make swift-build     Build inzonectl, the compatibility CLI, tools and service.' \
		'make swift-test      Run Swift unit tests without preparing vendor assets.' \
		'make build           Prepare assets and build the Swift executables and DSP plugin.' \
		'make check / test    Prepare assets, build, and run Swift tests without installing.' \
		'make gui-build       Build the Qt Quick desktop and Swift D-Bus service.' \
		'make gui-test        Build and smoke-test the desktop interface.' \
		'make gui-wayland-test Run native Wayland tests with an isolated KWin compositor.' \
		'make gui-install     Install the optional Qt desktop after make install.' \
		'make deb             Build the complete Debian package for the build distribution.' \
		'' \
		'Variables: INSTALL_HOME=$$HOME, FETCH_FLAGS=' \
		'Swift: SWIFT=swift, SWIFT_FLAGS=, SWIFT_CONFIGURATION=release, SWIFT_BINARY=.build/release/inzone-profile' \
		'Tools: SWIFT_TOOLS_BINARY=.build/release/inzone-tools' \
		'Service and CLI: SWIFT_SERVICE_BINARY=.build/release/inzone-service, SWIFT_CTL_BINARY=.build/release/inzonectl' \
		'DSP: SWIFTC=swiftc, SWIFT_DSP_FLAGS=-O -whole-module-optimization' \
		'Offline assets: make assets FETCH_FLAGS=--offline (requires prepared Swift packages and extraction tools)' \
		'Runtime: Embedded Swift CLI at $$INSTALL_HOME/.local/bin/inzonectl.' \
		'Configs: profile templates, WirePlumber rules, systemd user units, and udev rules.' \
		'Reinstall: back up existing files, refresh templates, and preserve user state and legacy installed files.' \
		'Run make without sudo; install writes user files first and requests administrator privileges only for fixed system paths.'
