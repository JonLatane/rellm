//! Servers of one cluster taking turns at what the machine has little of (a browser, ffmpeg), through the one that keeps the locks.

use tonic::{Code, Request};

use crate::protos::*;
use crate::tests::factories::*;
use crate::tests::server::{TestApi, access_token, configure, refusal, with_token};

const BROWSER: i32 = ClusterResource::Browser as i32;
const FFMPEG: i32 = ClusterResource::Ffmpeg as i32;
const MAGICK: i32 = ClusterResource::Imagemagick as i32;

/// The server that keeps the locks: one browser, two ffmpegs, and nothing said of ImageMagick.
fn conductor() -> TestApi {
    let api = TestApi::new();
    configure(&mut api.conn(), |c| {
        c.cluster_resources = Some(
            serde_json::to_value(ClusterResources {
                namespace_id: "main".to_string(),
                conductor_host: "main".to_string(),
                cluster_shared_secret: "hush".to_string(),
                conductor_state: Some(ClusterConductorState {
                    limits: vec![ClusterResourceLimit { resource: vec![BROWSER, FFMPEG], limit: vec![1, 2] }],
                    ..Default::default()
                }),
                ..Default::default()
            })
            .unwrap(),
        );
    });
    api
}

fn as_server<T>(secret: &str, message: T) -> Request<T> {
    let mut request = Request::new(message);
    request.metadata_mut().insert("cluster-shared-secret", secret.parse().unwrap());
    request
}

/// Who already has it, if `namespace` was refused.
async fn lock(api: &mut TestApi, namespace: &str, resources: &[i32]) -> Option<String> {
    let request = LockClusterResourcesRequest { namespace_id: namespace.to_string(), resources: resources.to_vec() };
    let answer = api.client.lock_cluster_resources(as_server("hush", request)).await.unwrap().into_inner();
    assert_eq!(answer.granted, answer.holder.is_none());
    answer.holder
}

fn free_request(namespace: &str, resources: &[i32]) -> FreeClusterResourcesRequest {
    FreeClusterResourcesRequest { namespace_id: namespace.to_string(), resources: resources.to_vec() }
}

async fn free(api: &mut TestApi, namespace: &str, resources: &[i32]) {
    api.client.free_cluster_resources(as_server("hush", free_request(namespace, resources))).await.unwrap();
}

#[tokio::test(flavor = "multi_thread")]
async fn what_one_server_holds_another_waits_for() {
    let mut api = conductor();
    assert_eq!(lock(&mut api, "one", &[BROWSER]).await, None);
    assert_eq!(lock(&mut api, "two", &[BROWSER]).await.as_deref(), Some("one"));
    // Asking again for what it has (its first answer was lost) is granted.
    assert_eq!(lock(&mut api, "one", &[BROWSER]).await, None);

    // Another server can't give it up for its holder.
    free(&mut api, "two", &[BROWSER]).await;
    assert_eq!(lock(&mut api, "two", &[BROWSER]).await.as_deref(), Some("one"));

    free(&mut api, "one", &[BROWSER]).await;
    assert_eq!(lock(&mut api, "two", &[BROWSER]).await, None);
}

#[tokio::test(flavor = "multi_thread")]
async fn as_many_hold_a_resource_as_its_limit_says() {
    let mut api = conductor();
    assert_eq!(lock(&mut api, "one", &[FFMPEG]).await, None);
    assert_eq!(lock(&mut api, "two", &[FFMPEG]).await, None);
    assert_eq!(lock(&mut api, "three", &[FFMPEG]).await.as_deref(), Some("one"));
    // One without a limit is for one at a time.
    assert_eq!(lock(&mut api, "one", &[MAGICK]).await, None);
    assert_eq!(lock(&mut api, "two", &[MAGICK]).await.as_deref(), Some("one"));
}

#[tokio::test(flavor = "multi_thread")]
async fn several_resources_are_granted_together_or_not_at_all() {
    let mut api = conductor();
    assert_eq!(lock(&mut api, "one", &[BROWSER]).await, None);
    assert_eq!(lock(&mut api, "two", &[MAGICK, BROWSER]).await.as_deref(), Some("one"));
    // So the one that was free still is.
    assert_eq!(lock(&mut api, "three", &[MAGICK]).await, None);
}

#[tokio::test(flavor = "multi_thread")]
async fn the_shared_secret_is_what_makes_a_server_one_of_the_cluster() {
    let mut api = conductor();
    for secret in ["", "wrong"] {
        let request = LockClusterResourcesRequest { namespace_id: "one".to_string(), resources: vec![BROWSER] };
        let refused = refusal(api.client.lock_cluster_resources(as_server(secret, request)).await);
        assert_eq!(refused, (Code::Unauthenticated, "invalid_shared_secret".to_string()));
        let refused = refusal(api.client.free_cluster_resources(as_server(secret, free_request("one", &[BROWSER]))).await);
        assert_eq!(refused, (Code::Unauthenticated, "invalid_shared_secret".to_string()));
    }
    // A server that is in no cluster has nothing to lock, whatever is said.
    configure(&mut api.conn(), |c| c.cluster_resources = None);
    let refused = refusal(api.client.lock_cluster_resources(as_server("", Default::default())).await);
    assert_eq!(refused, (Code::FailedPrecondition, "no_cluster_resources".to_string()));
}

#[tokio::test(flavor = "multi_thread")]
async fn a_person_frees_a_stuck_lock_with_just_that_permission() {
    let mut api = conductor();
    assert_eq!(lock(&mut api, "gone", &[BROWSER]).await, None);
    let (admin, operator) = {
        let conn = &mut api.conn();
        let admin = create_user(conn, "cluster_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let operator = create_user(conn, "cluster_operator");
        let operator = grant_permissions(conn, &operator, vec![Permission::EditClusterSettings]);
        (access_token(conn, &admin), access_token(conn, &operator))
    };
    let refused = refusal(api.client.free_cluster_resources(with_token(&admin, free_request("gone", &[BROWSER]))).await);
    assert_eq!(refused.1, "permission_EDIT_CLUSTER_SETTINGS_required");
    assert_eq!(lock(&mut api, "one", &[BROWSER]).await.as_deref(), Some("gone"));

    api.client.free_cluster_resources(with_token(&operator, free_request("gone", &[BROWSER]))).await.unwrap();
    assert_eq!(lock(&mut api, "one", &[BROWSER]).await, None);

    configure(&mut api.conn(), |c| c.cluster_resources = None);
    let refused = refusal(api.client.free_cluster_resources(with_token(&operator, free_request("gone", &[BROWSER]))).await);
    assert_eq!(refused, (Code::FailedPrecondition, "no_cluster".to_string()));
}
