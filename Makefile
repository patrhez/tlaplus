TLA_JAR := tools/tla2tools.jar
JAVA := $(shell if [ -x /opt/homebrew/opt/openjdk/bin/java ]; then echo /opt/homebrew/opt/openjdk/bin/java; elif [ -x /usr/local/opt/openjdk/bin/java ]; then echo /usr/local/opt/openjdk/bin/java; else command -v java; fi)
TLC_WORKERS := auto

.PHONY: help setup-jar version translate parse check run clean

help:
	@echo "TLA+ Demo Makefile"
	@echo "  make setup-jar                   Download latest tla2tools.jar into tools/"
	@echo "  make version                     Show Java and TLC versions"
	@echo "  make translate SPEC=path/Foo.tla Translate PlusCal to TLA+"
	@echo "  make parse SPEC=path/Foo.tla     Run SANY syntax/semantic checker"
	@echo "  make check SPEC=path/Foo.tla     Run TLC model checker (uses matching .cfg)"
	@echo "  make run SPEC=path/Foo.tla       Translate PlusCal, then run TLC"
	@echo "  make clean                       Remove temporary TLC state directories"

setup-jar:
	@mkdir -p tools
	curl -fSL -o $(TLA_JAR) https://github.com/tlaplus/tlaplus/releases/latest/download/tla2tools.jar

version:
	@$(JAVA) -version
	@$(JAVA) -cp $(TLA_JAR) tlc2.TLC -help | grep -m 1 "TLC -"
	@$(JAVA) -cp $(TLA_JAR) pcal.trans -help | head -n 1

translate:
	@test -n "$(SPEC)" || (echo "Usage: make translate SPEC=path/to/Spec.tla" && exit 1)
	$(JAVA) -cp $(TLA_JAR) pcal.trans $(SPEC)

parse:
	@test -n "$(SPEC)" || (echo "Usage: make parse SPEC=path/to/Spec.tla" && exit 1)
	$(JAVA) -cp $(TLA_JAR) tla2sany.SANY $(SPEC)

check:
	@test -n "$(SPEC)" || (echo "Usage: make check SPEC=path/to/Spec.tla" && exit 1)
	$(JAVA) -XX:+UseParallelGC -cp $(TLA_JAR) tlc2.TLC -workers $(TLC_WORKERS) -cleanup -config $(basename $(SPEC)).cfg $(SPEC)

run: translate check

clean:
	rm -rf states specs/*/states specs/*/*.old specs/*/*_TTrace_*
