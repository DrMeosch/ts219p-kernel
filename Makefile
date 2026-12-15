# QNAP TS-219P+ kernel builder. `make help` lists the targets.
# Typical update:  make nas-state && make source config build && make deploy && make verify
SHELL := /bin/bash
S := scripts

.PHONY: help deps nas-state source config build all size-report install-hooks \
        deploy deploy-reboot verify rollback prune recovery check-updates test lint check container-build clean distclean

help:
	@echo "Build side (no NAS access):"
	@echo "  deps             install build dependencies (Debian/Ubuntu host)"
	@echo "  source           fetch kernel source for KERNEL_TAG / newest v\$$KERNEL_SERIES.N, apply patches/"
	@echo "  config           base config + fragments -> .config, run checks"
	@echo "  build            compile, flash-size check, module check, .deb packages in out/<release>/"
	@echo "  all              source + config + build"
	@echo "  size-report      what is big in the kernel image (for trimming)"
	@echo "  check-updates    is there a newer v$$KERNEL_SERIES.N than the newest build? (exit 10 = yes)"
	@echo "  test / lint      offline tests / shellcheck   (check = both)"
	@echo "  container-build  run 'source config build' inside the Debian trixie container"
	@echo "NAS side (SSH to NAS_HOST):"
	@echo "  nas-state        read-only snapshot of the NAS + known-good kernel config"
	@echo "  install-hooks    install the DTB hook in /etc/kernel/ on the NAS"
	@echo "  deploy           preflight, install the newest built kernel, flash (no reboot)"
	@echo "  deploy-reboot    deploy, then reboot and verify"
	@echo "  verify           post-reboot health check"
	@echo "  rollback         flash the known-good Debian kernel back (RELEASE=... for another)"
	@echo "  prune            remove old custom kernels from the NAS (keeps 2 + known-good)"
	@echo "  recovery         TFTP recovery images of the known-good kernel (RELEASE=... for another)"

deps:          ; $(S)/setup-host.sh
nas-state:     ; $(S)/fetch-nas-state.sh
source:        ; $(S)/fetch-source.sh $(TAG)
config:        ; $(S)/configure.sh
build:         ; $(S)/build.sh
all: source config build
size-report:   ; $(S)/size-report.sh
install-hooks: ; $(S)/install-hooks.sh
deploy:        ; $(S)/deploy.sh $(RELEASE)
deploy-reboot: ; $(S)/deploy.sh $(RELEASE) --reboot
verify:        ; $(S)/verify.sh $(RELEASE)
rollback:      ; $(S)/rollback.sh $(RELEASE)
prune:         ; $(S)/prune.sh
recovery:      ; $(S)/prepare-recovery.sh $(RELEASE)
check-updates: ; $(S)/check-updates.sh
test:          ; tests/run.sh
lint:          ; shellcheck -x -S warning scripts/*.sh nas/*.sh nas/hooks/* tests/*.sh
check: lint test
container-build: ; $(S)/container.sh $(if $(TAG),TAG=$(TAG)) source config build

clean:
	rm -rf out/ logs/*.log
distclean: clean
	rm -rf build/
