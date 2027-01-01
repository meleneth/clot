.PHONY: build check lint test test-vm test-release example verify bench

export CLOT_UID := $(shell id -u)
export CLOT_GID := $(shell id -g)

build:
	docker compose build blood

check:
	./bin/blood --frozen check

lint:
	./bin/blood --frozen lint

test:
	./bin/blood --frozen test --engine native

test-vm:
	./bin/blood --frozen test --engine vm --skip-tag native-only

test-release:
	./bin/blood --frozen test --engine native --release

example:
	./bin/blood --frozen run --release fleet.main

bench:
	./bin/blood --frozen bench -k dispatch --samples 10

verify:
	docker compose run --rm --entrypoint /bin/bash blood ./bin/verify
