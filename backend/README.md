# Rellm Backend

[![Server CI/CD](https://github.com/JonLatane/rellm/actions/workflows/server_ci_cd.yml/badge.svg)](https://github.com/JonLatane/rellm/actions/workflows/server_ci_cd.yml) [![CodeQL](https://github.com/JonLatane/rellm/actions/workflows/codeql.yml/badge.svg)](https://github.com/JonLatane/rellm/actions/workflows/codeql.yml) [![Server E2E Videos](https://github.com/JonLatane/rellm/actions/workflows/server_e2e_videos.yml/badge.svg)](https://github.com/JonLatane/rellm/actions/workflows/server_e2e_videos.yml)

- [Rellm Backend](#rellm-backend)
  - [gRPC implementation](#grpc-implementation)
  - [Build and release management](#build-and-release-management)
  - [Architecture \& Data](#architecture--data)
    - [Marshaling Data](#marshaling-data)
      - [Media Data](#media-data)
  - [Building and running locally](#building-and-running-locally)
    - [Unit testing](#unit-testing)
    - [Local integration testing](#local-integration-testing)
  - [Deploying](#deploying)
    - [Deploying with TLS support](#deploying-with-tls-support)
    - [Testing your (or any) deployment](#testing-your-or-any-deployment)
  - [Building and Deploying Your Own Image](#building-and-deploying-your-own-image)


The backend of Rellm is built in Rust, with [Tonic](https://github.com/hyperium/tonic), [Rocket](http://rocket.rs), and [Diesel](https://diesel.rs), atop PostreSQL. Tonic (the Rellm gRPC API, native gRPC and gRPC-Web) and Rocket (the Elm web frontend, media and other HTTP endpoints) share ports 80 and 8000, and 443 if TLS is configured: a small front server (`src/servers/front.rs`) owns the ports and hands each request to one or the other.

## gRPC implementation
Rellm's BE uses [Tonic](https://github.com/hyperium/tonic), which uses [Prost](https://github.com/tokio-rs/prost) for Protobuf codegen. The BE implementation is unique from the FE implementations in that the BE codebase does *not* include the generated client/structs/traits/etc. Instead, the `.proto` files themselves integrate into the Cargo build system to essentially function as `.rs` source files to the build system.

## Build and release management
CI ([`server_ci_cd.yml`](../.github/workflows/server_ci_cd.yml)) builds, publishes and deploys every release from `main`.

As an end user, once you've set up per the quick setup, you can simply run this to apply updates:

```bash
git pull && make update_external_backend
```

Until Rellm is fairly complete, I'm not bothering with migrations. Be prepared to reset data until then. To reset your database/object storage (if you're using the K8s one and not a managed DB):

```bash
make delete_backend_postgres create_backend_postgres delete_backend_object_storage create_backend_object_storage restart_backend
```

or, more succinctly:

```bash
make delete_backend_data create_backend_data restart_backend
```

## Architecture & Data

Rellm BE is, fundamentally, mostly a dumb Diesel-DB-model to Prost-gRPC-interface translator that respects permissions¹. The two fundamental modules to understand are [`models`](https://github.com/JonLatane/rellm/tree/main/backend/src/models) (the Diesel ORM models and related access methods) and [`protos`](https://github.com/JonLatane/rellm/tree/main/backend/src/protos) (the generated gRPC models/server trait/client interface [unused in the BE for now]). Most of Rellm's BE code is a matter of transforming between `models::DieselType` (say, `models::Post`) and `protos::GrpcType` (say, `protos::Post`).

In many cases, like server configuration, Rellm BE uses [serde](https://serde.rs) (Rust JSON) along with [prost](https://github.com/tokio-rs/prost) (Rust Protobuf, the core/encoding layer for [Tonic](https://github.com/hyperium/tonic)) and [diesel](https://diesel.rs) (Rust DB) to transform data between Postgres JSONB columns and gRPC models.

Though it's only been started on, Rellm's API-model mappings are designed to be pretty deeply metaprogrammable with Rust. This could be a great contribution opportunity for other devs!

¹ *(**Mostly** respects permissions, except not on Media at all yet 😬😅. PRs for tests and/or fixes for permissions issues would make wonderful contributions!)*

### Marshaling Data

Just to differentiate from the "serializers" we're used to, and because it has fewer syllables, Rellm's serialization module is named [`marshaling`](https://github.com/JonLatane/rellm/tree/main/backend/src/marshaling). A keen observer may notice that the Protos have types that are derived from numerous DB sources. To keep things sane, Rellm uses the `Marshalable` prefix to denote types derived from multiple Diesel sources to straightforwardly convert them.

The basic things to know are:

* [`MarshalablePost`](https://github.com/JonLatane/rellm/tree/main/backend/src/marshaling/post_marshaling.rs) and [`MarshalableEvent`](https://github.com/JonLatane/rellm/tree/main/backend/src/marshaling/event_marshaling.rs) contain exactly the data from `models::Post`, `models::Author` (a subset of `models::User`), and `models::Event`.
* `MarshalablePost` has a vector of replies and is designed to facilitate multi-layer reply loading.
* A `MarshalableEvent` contains a `MarshalablePost`.

#### Media Data

Media data is designed to be loosely coupled from the rest of the system. There is a `media` table, but the `posts` table does not have a foreign key relationship with `media` (though `users` and `groups` do). To facilitate access, when using `Marshalable` types that may contain media, the `MediaLookup` type is provided.

Another way of thinking about this: the primary function of any Rellm RPC is to load Post, Event, and User data. After that, it loads `MediaReference`s in a separate pass for the entire result set, at marshaling time. So, conversion of any Rellm type to a


## Building and running locally
Use `cargo build` and `cargo run` from here (`backend/`) to run against your local database. `make build` and `make run` simply mirror these to avoid confusion. Make targets assume you have a fairly "normal" local Postgres setup with `createdb` and `dropdb` commands in your `PATH`.

### Unit testing
TBD. Should be a matter of doing a `cargo test`. Ideally there shoouldn't be so much logic that we *need* a lot of unit tests. This is kinda the point.

### Local integration testing
Some really dumb integration tests are provided in `backend/Makefile`. You need `grpc_cli` installed (`brew install grpc_cli`). `make test_list_services` and `make test_authentication` will test Rellm's gRPC reflection and the actual authentication locally with `grpc_cli`.

## Deploying
The quickest way to deploy is to run `make -C deploys create_backend_data create_internal_backend NAMESPACE=my-site` from the root of this repo. This will create a database, object storage and two `rellm` service replicas in your Kubernetes cluster. No compilation required. Note that by default, Rellm will run without TLS, so passwords, tokens, and everything goes back and forth as plain text!

### Deploying with TLS support
1. Initial TLS Setup
    1. Generate a 100-char CA Cert password and two 20-char Challenge Passwords. Save these.
    2. `make certs_generate`
        * You need to answer at least one question; really, you should just answer everything fully here. But you do you.
        * Use the cert password and challenge passwords you saved above when prompted.
    3. `make certs_store_in_k8s`
        * The certs you generated will be stored in `secret tls rellm-generated-tls` and `configmap rellm-generated-ca` in your k8s.
2. `make create_backend_postgres` to create a Postgres instance named `rellm-postgres`. Its `admin` password is randomly generated into the namespace's `rellm-data-credentials` Secret (see [`deploys/README.md`](../deploys/README.md#credentials); `make get_all_storage_credentials` prints it).
    * `make [update,restart,delete]_db_deployment` are all valid targets, too.
3. `make create_internal_backend([^_]) to deploy the Rellm backend.
    * `make [update,restart,delete]_be_deployment` and `make deploy_be_get_pods` are all valid targets, too.
4. Optional: Validate TLS setup
    1. `kubectl get pods` and get the ID of your first pod, say `rellm-646c9f8699-kthkr`.
        * Make sure the pods are freshly created from your deploy and Running.
    2. `kubectl logs <pod-id>` to view the logs. You should see the text `TLS successfully configured.`. If not, um... figure it out and make a PR! 😉
        * You can also [install `kail`](https://github.com/boz/kail#installing) and just `kail -d rellm` 🚀

### Testing your (or any) deployment
Once you've deployed, get the EXTERNAL-IP of your instance/community:

```sh
$ kubectl get services     
NAME               TYPE           CLUSTER-IP       EXTERNAL-IP       PORT(S)           AGE
rellm            LoadBalancer   10.245.181.122   178.128.143.154   443:31509/TCP     5d7h
rellm-postgres   ClusterIP      10.245.56.115    <none>            5432/TCP          38m
kubernetes         ClusterIP      10.245.0.1       <none>            443/TCP           106d
```

You should be able to `grpcurl -plaintext 178.128.143.154:80 list` (or, once TLS is configured, `grpcurl my-site.example.com:443 list`) and see both Rellm and the gRPC reflection service (that lets you list services)! You can test against my instance with `grpcurl jonline.io.getj.online:443 list`.

## Building and Deploying Your Own Image
Images are built by CI ([`server_ci_cd.yml`](../.github/workflows/server_ci_cd.yml)), not by hand. To build your own version of Rellm:

1. Fork this repo, enable GitHub Actions on it, and set the `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` repository secrets to your own Docker Hub account.
2. Push to your fork's `main`. CI pushes `rellm`, `rellm_preview_generator` and `rellm_embeddings` images to your account, tagged with the version in `Cargo.toml` (and with that version plus the commit). The later jobs, which deploy to and release this project's own sites, need secrets and a cluster your fork doesn't have; remove or adapt them.
3. Replace `docker.io/jonlatane` with your account in the `image:` lines of [`deploys/k8s`](../deploys/k8s), then deploy from your checkout: `make -C deploys create_backend_data create_internal_backend NAMESPACE=my-site`.
