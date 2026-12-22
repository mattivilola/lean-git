.DEFAULT_GOAL := help
.PHONY: help build test run demo capture benchmark doctor release verify install publish
help:
	@echo "make build | run | test | demo | capture | benchmark"
	@echo "Maintainers: make doctor | release | verify | install | publish"
build:
	./script/build_and_run.sh --build
run:
	./script/build_and_run.sh
demo:
	./script/build_and_run.sh --demo
test:
	swift test -c release
capture:
	./script/build_and_run.sh --capture
benchmark:
	./script/measure-reader.sh
doctor:
	swift package resolve
	python3 script/release.py doctor
release: test
	python3 script/release.py release
verify install publish:
	python3 script/release.py $@
