.NOTPARALLEL:
.PHONY: protos docs
.DEFAULT_GOAL := default


default: protos docs graphs

run_backend:
	$(MAKE) -C backend run
# Periodic jobs (delete_expired_tokens, sync_sources, ...), each in a forked loop; see backend/background_jobs.sh.
run_background_jobs:
	cd backend && ./background_jobs.sh
# Link-preview image generator (generate_link_preview_images, which launches its own headless Brave)
# on a 120s loop, like backend/preview_generator_job.sh does in prod -- but via `cargo run`, since that
# script expects a prebuilt ./generate_link_preview_images next to it and has a random startup delay.
run_preview_generator:
	cd backend && while true; do RELLM_LOG_JOB_NAME=generate_link_preview_images cargo run --bin generate_link_preview_images; sleep 120; done
# Semantic search services (the backend's `rellm_embeddings` image, run from source here with their cargo
# features). The model service is the only code that loads an embedding model -- servers and jobs just call it
# (RELLM_EMBEDDING_SERVICE_URL in backend/.env, see .env-example). The vector service is optional.
run_embedding_service:
	$(MAKE) -C backend run_embedding_service
run_vector_service:
	$(MAKE) -C backend run_vector_service
run_elm:
	$(MAKE) -C frontends/elm-spa run
run_tamagui:
	$(MAKE) -C frontends/tamagui run
run_flutter:
	$(MAKE) -C frontends/flutter run

stop_backend:
	$(MAKE) -C backend local_instances_stop
# TERM makes background_jobs.sh's trap kill each job loop's process group (incl. any `cargo run` child).
stop_background_jobs:
	-pkill -TERM -f '[b]ackground_jobs.sh'
# Matches the loop's shell, cargo and the binary at once. The [g] keeps pkill from matching its own sh -c.
stop_preview_generator:
	-pkill -TERM -f '[g]enerate_link_preview_images'
stop_embedding_service:
	-pkill -TERM -f '[e]mbedding_service'
stop_vector_service:
	-pkill -TERM -f '[v]ector_search_service'
stop_elm:
	$(MAKE) -C frontends/elm-spa stop_background_servers
# Next.js dev server (`yarn web`) listens on port 3000 by default.
stop_tamagui:
	-lsof -ti:3000 | xargs kill
# `fvm flutter run` has no fixed port; kill the flutter tool process itself.
stop_flutter:
	-pkill -f 'flutter_tools.*run'

# Tries every dev server; `-` ignores failures from ones that aren't running.
stop_dev_servers:
	-$(MAKE) stop_backend
	-$(MAKE) stop_background_jobs
	-$(MAKE) stop_preview_generator
	-$(MAKE) stop_embedding_service
	-$(MAKE) stop_vector_service
	-$(MAKE) stop_elm
	-$(MAKE) stop_tamagui
	-$(MAKE) stop_flutter

# Every run_tmux* target below takes these options, each adding a pane after Elm:
#   WITH_EMBEDDINGS=1  the embedding model service (make run_embedding_service, port 8090)
#   WITH_VECTOR=1      the per-namespace vector search service (make run_vector_service, port 8091)
# e.g. `make run_tmux_with_jobs WITH_EMBEDDINGS=1 WITH_VECTOR=1`, or just `make run_tmux_with_semantic_search`.
# The backend and jobs panes need RELLM_EMBEDDING_SERVICE_URL (and optionally RELLM_VECTOR_SERVICE_URL) in
# backend/.env to use them.
TMUX_EXTRA_PANES = $(if $(WITH_EMBEDDINGS),split-window -h \; select-pane -T 'Embedding Service' \; send-keys 'make run_embedding_service' C-m \; ,)$(if $(WITH_VECTOR),split-window -h \; select-pane -T 'Vector Service' \; send-keys 'make run_vector_service' C-m \; ,)

# Backend on the left, Elm on the right, in one tmux session -- `mouse on` lets you click a pane to
# focus it (or drag its border to resize, or click the status bar to switch windows) instead of
# needing tmux's own keybindings. Pane titles (shown via `pane-border-status`) label which is which.
# `automatic-rename off` + `rename-window`/`set-titles-string` keep the window/terminal-tab title a
# fixed "rellm: run_tmux" -- without it, tmux relabels the window after whatever's currently in the
# foreground (`make`, then `cargo`/`npx`, etc.), which is how you got a tab just called "make".
# Kills any previous `rellm` session first so re-running this is always safe.
run_tmux:
	-tmux kill-session -t rellm 2>/dev/null
	tmux new-session -d -s rellm \; \
		set-option -g mouse on \; \
		set-option -g pane-border-status top \; \
		set-option -g automatic-rename off \; \
		set-option -g set-titles on \; \
		set-option -g set-titles-string 'rellm: run_tmux' \; \
		rename-window 'rellm: run_tmux' \; \
		select-pane -T 'Backend' \; \
		send-keys 'cd backend' C-m \; \
		send-keys 'make run' C-m \; \
		split-window -h \; \
		select-pane -T 'Elm' \; \
		send-keys 'cd frontends/elm-spa' C-m \; \
		send-keys 'make run' C-m \; \
		$(TMUX_EXTRA_PANES)select-layout even-horizontal \; \
		select-pane -t '{left}' \; \
		attach-session

fresh_run_tmux: stop_dev_servers run_tmux

# Same as run_tmux, with the background jobs (backend/background_jobs.sh) in a "Jobs" pane on the
# far left: Jobs | Backend | Elm. `select-layout even-horizontal` evens out the three panes (the
# successive `split-window -h`s would otherwise leave Jobs with half the width).
run_tmux_with_jobs:
	-tmux kill-session -t rellm 2>/dev/null
	tmux new-session -d -s rellm \; \
		set-option -g mouse on \; \
		set-option -g pane-border-status top \; \
		set-option -g automatic-rename off \; \
		set-option -g set-titles on \; \
		set-option -g set-titles-string 'rellm: run_tmux_with_jobs' \; \
		rename-window 'rellm: run_tmux_with_jobs' \; \
		select-pane -T 'Jobs' \; \
		send-keys 'cd backend' C-m \; \
		send-keys './background_jobs.sh' C-m \; \
		split-window -h \; \
		select-pane -T 'Backend' \; \
		send-keys 'cd backend' C-m \; \
		send-keys 'make run' C-m \; \
		split-window -h \; \
		select-pane -T 'Elm' \; \
		send-keys 'cd frontends/elm-spa' C-m \; \
		send-keys 'make run' C-m \; \
		$(TMUX_EXTRA_PANES)select-layout even-horizontal \; \
		select-pane -t '{left}' \; \
		attach-session

fresh_run_tmux_with_jobs: stop_dev_servers run_tmux_with_jobs

# Same again, with the preview generator on the far left too: Preview Generator | Jobs | Backend | Elm.
run_tmux_with_everything:
	-tmux kill-session -t rellm 2>/dev/null
	tmux new-session -d -s rellm \; \
		set-option -g mouse on \; \
		set-option -g pane-border-status top \; \
		set-option -g automatic-rename off \; \
		set-option -g set-titles on \; \
		set-option -g set-titles-string 'rellm: run_tmux_with_everything' \; \
		rename-window 'rellm: run_tmux_with_everything' \; \
		select-pane -T 'Preview Generator' \; \
		send-keys 'make run_preview_generator' C-m \; \
		split-window -h \; \
		select-pane -T 'Jobs' \; \
		send-keys 'cd backend' C-m \; \
		send-keys './background_jobs.sh' C-m \; \
		split-window -h \; \
		select-pane -T 'Backend' \; \
		send-keys 'cd backend' C-m \; \
		send-keys 'make run' C-m \; \
		split-window -h \; \
		select-pane -T 'Elm' \; \
		send-keys 'cd frontends/elm-spa' C-m \; \
		send-keys 'make run' C-m \; \
		$(TMUX_EXTRA_PANES)select-layout even-horizontal \; \
		select-pane -t '{left}' \; \
		attach-session

fresh_run_tmux_with_everything: stop_dev_servers run_tmux_with_everything

# Convenience: Jobs | Backend | Elm | Embedding Service | Vector Service -- everything semantic search needs.
run_tmux_with_semantic_search:
	$(MAKE) run_tmux_with_jobs WITH_EMBEDDINGS=1 WITH_VECTOR=1

fresh_run_tmux_with_semantic_search: stop_dev_servers run_tmux_with_semantic_search

build_backend:
	$(MAKE) -C backend build
build_elm:
	$(MAKE) -C frontends/elm-spa build
build_tamagui:
	$(MAKE) -C frontends/tamagui build
build_flutter:
	$(MAKE) -C frontends/flutter build

test: default test_backend test_elm test_tamagui test_flutter

test_backend:
	$(MAKE) -C backend test
test_elm:
	$(MAKE) -C frontends/elm-spa test
test_tamagui:
	$(MAKE) -C frontends/tamagui test
# Full-stack end-to-end test: two real servers (own DB + bucket each, on the shared local Postgres/Silo) plus the Elm SPA
# in a headless browser. Not part of `make test`; see e2e/README.md (E2E_BUILD_ELM=1 builds the Elm SPA first).
test_e2e:
	$(MAKE) -C backend test_e2e
local_e2e_create:
	$(MAKE) -C backend local_e2e_create

typecheck_tamagui:
	$(MAKE) -C frontends/tamagui typecheck
test_flutter:
	$(MAKE) -C frontends/flutter test
# Tests for deploys/'s Makefiles and scripts; no cluster needed (see deploys/README.md).
test_deploys:
	$(MAKE) -C deploys test


############################################################################
# DEPLOYMENT-RELATED TARGETS: More in deploys/Makefile
############################################################################
# Describe your BE deployment in the current namespace.
get_backend_all:
	$(MAKE) -C deploys get_backend_all

generate_vapid_push_key_pair:
	$(MAKE) -C deploys generate_vapid_push_key_pair

# Targets for deploying Rellm to your K8s cluster.
# Internal or external refers to whether the service is exposed to the internet.
# External is the default, but internal is useful for testing, and could
# save lots of money if you want to host many servers from a single LoadBalancer/IP.
create_external_backend:
	$(MAKE) -C deploys create_external_backend
create_internal_backend:
	$(MAKE) -C deploys create_internal_backend
update_external_backend:
	$(MAKE) -C deploys update_external_backend
update_internal_backend:
	$(MAKE) -C deploys update_internal_backend
restart_backend:
	$(MAKE) -C deploys restart_backend
delete_backend:
	$(MAKE) -C deploys delete_backend
get_backend_version:
	@$(MAKE) -C deploys/releases get_backend_version

# Targets for managing an existing deployment on your K8s cluster, so you can quickly setup DNS and setup an admin.
backend_shell:
	$(MAKE) -C deploys backend_shell
get_backend_external_ip:
	$(MAKE) -C deploys get_backend_external_ip
monitor_backend_rollout:
	$(MAKE) -C deploys monitor_backend_rollout

# General targets for creating/deleting Postgres/object storage for Rellm. For more granuar control, use deploys/Makefile directly.
create_backend_data:
	$(MAKE) -C deploys create_backend_data
delete_backend_data:
	$(MAKE) -C deploys delete_backend_data
update_backend_data:
	$(MAKE) -C deploys update_backend_data

# Onboard a namespace onto the shared central Postgres/object storage (deploys/central_storage)
# instead of provisioning its own -- see deploys/central_storage/README.md. Use in place of
# create_backend_data/create_internal_backend above.
create_backend_central_data:
	$(MAKE) -C deploys create_backend_central_data
get_all_storage_credentials:
	$(MAKE) -C deploys get_all_storage_credentials
create_internal_central_data_backend:
	$(MAKE) -C deploys create_internal_central_data_backend
update_internal_central_data_backend:
	$(MAKE) -C deploys update_internal_central_data_backend


# Manage the shared Traefik ingress (lets many Rellm instances, each in
# their own namespace/domain, share a single LoadBalancer/external IP instead
# of one each). See deploys/ingress/README.md.
create_ingress:
	$(MAKE) -C deploys/ingress create_ingress
remove_ingress:
	$(MAKE) -C deploys/ingress remove_ingress
get_ingress_external_ip:
	$(MAKE) -C deploys/ingress get_ingress_external_ip
deploy_ingress_restart:
	$(MAKE) -C deploys/ingress deploy_ingress_restart
add_ingress_domain:
	$(MAKE) -C deploys/ingress add_ingress_domain
remove_ingress_domain:
	$(MAKE) -C deploys/ingress remove_ingress_domain
list_ingress_domains:
	$(MAKE) -C deploys/ingress list_ingress_domains

# Manage the shared Stalwart mail server (lets Rellm instances receive mail at
# <username>@yourdomain without each one speaking SMTP itself). See deploys/email/README.md.
create_email_admin_secret:
	$(MAKE) -C deploys/email create_email_admin_secret
create_email:
	$(MAKE) -C deploys/email create_email
remove_email:
	$(MAKE) -C deploys/email remove_email
restart_email:
	$(MAKE) -C deploys/email restart_email
deploy_email_get_ip:
	$(MAKE) -C deploys/email deploy_email_get_ip
deploy_email_restart:
	$(MAKE) -C deploys/email deploy_email_restart
deploy_email_admin_port_forward:
	$(MAKE) -C deploys/email deploy_email_admin_port_forward
add_email_domain:
	$(MAKE) -C deploys/email add_email_domain
list_email_domains:
	$(MAKE) -C deploys/email list_email_domains

# Manage the shared central Postgres/object storage (lets many Rellm namespaces share just 2
# PVCs instead of 2 each - see deploys/central_storage/README.md). Onboard a namespace onto it
# with create_backend_central_data + create_internal_central_data_backend above.
create_central_storage:
	$(MAKE) -C deploys/central_storage create_central_storage
update_central_storage:
	$(MAKE) -C deploys/central_storage update_central_storage
delete_central_storage:
	$(MAKE) -C deploys/central_storage delete_central_storage

############################################################################
# BE/LOCAL TESTING/DEVOPS RESEARCH TARGETS
############################################################################
local_db_create:
	$(MAKE) -C backend local_db_create
local_db_drop:
	$(MAKE) -C backend local_db_drop
local_db_reset:
	$(MAKE) -C backend local_db_reset
local_db_connect:
	$(MAKE) -C backend local_db_connect

local_object_storage_create:
	$(MAKE) -C backend local_object_storage_create
local_object_storage_delete:
	$(MAKE) -C backend local_object_storage_delete

############################################################################
# FULLSTACK DEV/RELEASE-RELATED TARGETS: More in deploys/releases/Makefile
############################################################################

# Fails unless `protoc` is the version CI regenerates with (protos/PROTOC_VERSION); see protos/check_protoc_version.sh.
check_protoc_version:
	@protos/check_protoc_version.sh

# Update frontend protos and docs
protos: check_protoc_version
	$(MAKE) -C frontends/flutter protos
	cd frontends/tamagui && yarn protos
	$(MAKE) -C frontends/elm-spa protos

# Full-Stack dev targets
# Excludes generated Dart and TypeScript Protobuf files we save in the repo.
lines_of_code:
	git ls-files | grep -v generated | xargs cloc

# Docs-related targets: more in docs/Makefile
docs:
	$(MAKE) -C docs docs

documentation:
	$(MAKE) -C docs documentation

html_docs:
	$(MAKE) -C docs html_docs

graphs:
	$(MAKE) -C docs graphs

