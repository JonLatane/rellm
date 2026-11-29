include .env
export

.NOTPARALLEL:

# Local BE dev targets
run:
	cargo run

# The semantic search services (the `rellm_embeddings` image's binaries, behind cargo features so the server and jobs
# never contain model code). The model service downloads its model on first run into RELLM_EMBEDDING_CACHE_DIR
# (default ~/.cache/rellm/embedding_models); it needs RELLM_EMBEDDING_SERVICE_SECRET, or RELLM_EMBEDDING_SERVICE_INSECURE=1.
# Point the backend at them with RELLM_EMBEDDING_SERVICE_URL / RELLM_VECTOR_SERVICE_URL in .env.
run_embedding_service:
	cargo run --features embedding-service --bin embedding_service
run_vector_service:
	cargo run --features vector-service --bin vector_search_service

test:
	cargo test

build:
	cargo build

clean:
	cargo clean

clean_protos:
	cargo clean -p prost-build

rebuild_fe_and_run:
	$(MAKE) -C ../frontends/tamagui rebuild_fe
	$(MAKE) run

rebuild_tamagui_and_run:
	$(MAKE) -C ../frontends/tamagui rebuild_fe
	$(MAKE) run

rebuild_elm_and_run:
	$(MAKE) -C ../frontends/elm-spa build
	$(MAKE) run

rebuild_protos: clean_protos build

local_db_create:
	createdb rellm_dev
local_db_drop:
	dropdb rellm_dev
local_db_reset: local_instances_stop local_db_drop local_db_create
local_db_connect:
	psql $(DATABASE_URL)

# Separate DB `cargo test` runs specs against (see backend/src/tests/), so specs never touch
# rellm_dev's data. Mirrors the local_db_* targets above; migrations are applied automatically
# on first test run (see src/tests/factories.rs), not here.
local_test_db_create:
	createdb rellm_test
local_test_db_drop:
	dropdb rellm_test
local_test_db_reset: local_test_db_drop local_test_db_create

# End-to-end tests (`make test_e2e`, see ../e2e/README.md) boot several real servers at once, each with its own
# database on the shared Postgres and its own bucket on the shared Silo. These targets are separate from rellm_dev
# and rellm_test so an e2e run never touches dev data or `cargo test`'s database. Override the lists to run more servers.
E2E_DATABASES ?= rellm_e2e_a rellm_e2e_b
E2E_BUCKETS ?= rellm-e2e-a rellm-e2e-b

local_e2e_db_create:
	@for db in $(E2E_DATABASES); do \
		psql -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname='$$db'" | grep -q 1 || createdb $$db; \
	done
local_e2e_db_drop:
	@for db in $(E2E_DATABASES); do dropdb --if-exists $$db; done
local_e2e_db_reset: local_e2e_db_drop local_e2e_db_create

MAKEFILE_PATH := $(abspath $(lastword $(MAKEFILE_LIST)))
MAKEFILE_DIR := $(dir $(MAKEFILE_PATH))

local_object_storage_start:
	docker start rellm-dev-object-storage

local_object_storage_create:
	$(MAKE) local_object_storage_start || $(MAKE) _do_local_object_storage_create

# pgsty/silo, not quay.io/minio/minio -- MinIO's OSS project was archived in 2026 and
# quay.io/minio/minio now 401s "unauthorized" on anonymous pulls of every tag. pgsty/silo is
# a drop-in, MinIO-API-compatible fork that accepts the exact same `server /data
# --console-address ":9090"` invocation and MINIO_ROOT_USER/MINIO_ROOT_PASSWORD env vars.
_do_local_object_storage_create:
	docker run -d -p 9000:9000 -p 9090:9090 --name rellm-dev-object-storage -v $(MAKEFILE_DIR)/.object-storage-data:/data -e "MINIO_ROOT_USER=ROOTNAME" -e "MINIO_ROOT_PASSWORD=CHANGEME123" pgsty/silo:latest server /data --console-address ":9090"

local_object_storage_delete:
	docker stop rellm-dev-object-storage
	docker rm rellm-dev-object-storage

local_object_storage_wait:
	@until curl -sf $(OBJECT_STORAGE_ENDPOINT)/minio/health/live >/dev/null; do sleep 1; done

# One bucket per e2e server on the same Silo the dev server uses. (A server creates its own bucket on first start;
# making them here lets a bucket problem fail the setup step rather than a server boot.) Signed S3 PUT via curl's
# --aws-sigv4, so no `mc`/`aws` CLI is needed; HTTP 409 means the bucket already exists.
local_e2e_object_storage_create: local_object_storage_create local_object_storage_wait local_e2e_buckets_create

# Just the buckets, for a Silo that is already running (CI starts it as a plain container).
local_e2e_buckets_create:
	@for b in $(E2E_BUCKETS); do \
		code=$$(curl -s -o /dev/null -w '%{http_code}' -X PUT --aws-sigv4 "aws:amz:$${OBJECT_STORAGE_REGION:-us-east-1}:s3" \
			--user "$(OBJECT_STORAGE_ACCESS_KEY):$(OBJECT_STORAGE_SECRET_KEY)" $(OBJECT_STORAGE_ENDPOINT)/$$b); \
		case $$code in 200|409) echo "bucket $$b ready";; *) echo "creating bucket $$b failed: HTTP $$code" >&2; exit 1;; esac; \
	done

local_e2e_create: local_e2e_db_create local_e2e_object_storage_create

# Boots two servers (separate DBs/buckets, on loopback addresses 127.0.0.2 and 127.0.0.3) and runs ../e2e/multi_server.cjs.
test_e2e: local_e2e_db_reset local_e2e_create
	../e2e/run.sh


local_instances_stop:
	-killall rellm

prepare_integration_test: local_instances_stop
	cargo build
	(cargo run &)
	sleep 3

test_list_services: prepare_integration_test
	grpcurl $(TEST_GRPC_TARGET) list
	grpcurl $(TEST_GRPC_TARGET) list rellm.Rellm
	grpcurl $(TEST_GRPC_TARGET) rellm.Rellm/GetServiceVersion
	$(MAKE) local_instances_stop

test_authentication_local: local_db_reset prepare_integration_test
	grpcurl -plaintext -d '{"username": "test", "password": "testpass"}' localhost:27707 rellm.Rellm/CreateAccount
	! grpcurl -plaintext -d '{"username": "test", "password": "expect_error_dup_username"}' localhost:27707 rellm.Rellm/CreateAccount
	grpcurl -plaintext -d '{"username": "test", "password": "testpass"}' localhost:27707 rellm.Rellm/Login
	! grpcurl -plaintext -d '{"username": "test", "password": "expect_error_wrong_password"}' localhost:27707 rellm.Rellm/Login
	@echo ''
	@echo 'Authentication test successful.'
	@echo ''
	$(MAKE) local_instances_stop

test_authentication_remote:
	grpcurl -d '{"username": "test", "password": "testpass"}' $(TEST_GRPC_TARGET) rellm.Rellm/CreateAccount
	! grpcurl -d '{"username": "test", "password": "expect_error_dup_username"}' $(TEST_GRPC_TARGET) rellm.Rellm/CreateAccount
	grpcurl -d '{"username": "test", "password": "testpass"}' $(TEST_GRPC_TARGET) rellm.Rellm/Login
	! grpcurl -d '{"username": "test", "password": "expect_error_wrong_password"}' $(TEST_GRPC_TARGET) rellm.Rellm/Login
	@echo ''
	@echo 'Authentication test successful.'
	@echo ''
