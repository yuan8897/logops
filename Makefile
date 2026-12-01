.PHONY: init build up check report backup restore-check verify
init:
	./init.sh
build:
	docker compose build --pull=false web
up:
	./deploy.sh
check:
	./check.sh
report:
	bash tools/daily-report.sh
backup:
	bash tools/database.sh backup
restore-check:
	bash tools/database.sh verify
verify:
	bash tests/analyze-tests.sh
