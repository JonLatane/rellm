//! `StreamInbox` from a client's side: what arrives, when it ends, and how it is taken up again. (`inbox_tests` has the pieces.)

use std::time::Duration;

use diesel::*;
use tonic::{Code, Streaming};

use crate::models;
use crate::protos::*;
use crate::schema::{inbox_events, user_refresh_tokens, users};
use crate::tests::factories::*;
use crate::tests::server::{TestApi, access_token, refusal, with_token};

async fn open(api: &TestApi, token: &str, resume_from: Option<prost_wkt_types::Timestamp>) -> Streaming<InboxFrame> {
    api.client.clone().stream_inbox(with_token(token, StreamInboxRequest { resume_from })).await.expect("the stream opens").into_inner()
}

fn titled(subject: &str) -> MessageOpts {
    MessageOpts { subject: Some(subject.to_string()), ..Default::default() }
}

/// Someone who may read their messages, signed in, and someone to write to them.
fn two_users(api: &TestApi, name: &str) -> (models::User, models::User, String) {
    let mut conn = api.conn();
    let user = create_user(&mut conn, name);
    let user = grant_permissions(&mut conn, &user, vec![Permission::ReadPersonalMessages]);
    let other = create_user(&mut conn, &format!("{name}_friend"));
    let token = access_token(&mut conn, &user);
    // (The whole spec is one moment to the database, so being granted that would be news to every stream.)
    delete(inbox_events::table).execute(&mut conn).unwrap();
    (user, other, token)
}

/// The next frame; changes are looked for once a second.
async fn next(stream: &mut Streaming<InboxFrame>) -> Result<InboxFrame, tonic::Status> {
    let frame = tokio::time::timeout(Duration::from_secs(20), stream.message()).await.expect("a frame in time");
    frame.map(|frame| frame.expect("the stream goes on"))
}

fn subject(event: &InboxEvent) -> Option<String> {
    event.message.as_ref().and_then(|m| m.subject.clone())
}

#[tokio::test(flavor = "multi_thread")]
async fn a_stream_begins_with_the_inbox_and_goes_on_with_what_changes() {
    let api = TestApi::new();
    let (user, other, token) = two_users(&api, "stream_reader");
    create_message(&mut api.conn(), Some(&other), &[&user], titled("Earlier"));
    let mut stream = open(&api, &token, None).await;
    let first = next(&mut stream).await.unwrap();
    let inbox = first.snapshot.expect("it begins with a snapshot");
    assert_eq!(inbox.messages.iter().map(|m| m.subject.as_deref()).collect::<Vec<_>>(), [Some("Earlier")]);
    assert!(first.cursor.is_some() && first.event.is_none());

    create_message(&mut api.conn(), Some(&other), &[&user], titled("Just now"));
    // (Everything here happens at one database time, so the earlier message may be announced as well.)
    let mut heard = vec![];
    while !heard.contains(&Some("Just now".to_string())) {
        let frame = next(&mut stream).await.unwrap();
        assert!(frame.snapshot.is_none() && frame.cursor.is_some());
        heard.push(subject(&frame.event.expect("an event")));
    }

    // What they may see has changed: everything is sent anew.
    grant_permissions(&mut api.conn(), &user, vec![Permission::ReadPersonalMessages, Permission::ViewPosts]);
    loop {
        if let Some(inbox) = next(&mut stream).await.unwrap().snapshot {
            assert_eq!(inbox.messages.len(), 2);
            break;
        }
    }

    // Signed out elsewhere: the next change isn't delivered any more.
    delete(user_refresh_tokens::table.filter(user_refresh_tokens::user_id.eq(user.id))).execute(&mut api.conn()).unwrap();
    create_message(&mut api.conn(), Some(&other), &[&user], titled("Too late"));
    let end = loop {
        match next(&mut stream).await {
            Ok(frame) => assert_ne!(frame.event.as_ref().and_then(subject).as_deref(), Some("Too late")),
            Err(status) => break status,
        }
    };
    assert_eq!(end.code(), Code::Unauthenticated);
    assert_eq!(stream.message().await.unwrap(), None, "and that is the end");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_dropped_stream_is_resumed_from_its_cursor() {
    let api = TestApi::new();
    let (user, other, token) = two_users(&api, "stream_resumer");
    let mut stream = open(&api, &token, None).await;
    let cursor = next(&mut stream).await.unwrap().cursor;
    drop(stream);

    let mut stream = open(&api, &token, cursor.clone()).await;
    let resumed = next(&mut stream).await.unwrap();
    assert_eq!((resumed.snapshot, resumed.event), (None, None), "nothing was missed, and the client hears that at once");
    drop(stream);

    create_message(&mut api.conn(), Some(&other), &[&user], titled("Meanwhile"));
    let mut stream = open(&api, &token, cursor.clone()).await;
    assert_eq!(subject(&next(&mut stream).await.unwrap().event.unwrap()).as_deref(), Some("Meanwhile"));
    assert_eq!(next(&mut stream).await.unwrap().event, None, "then the cursor moves");
    drop(stream);

    let long_ago = cursor.map(|c| prost_wkt_types::Timestamp { seconds: c.seconds - 24 * 60 * 60, nanos: 0 });
    for too_old in [long_ago, Some(prost_wkt_types::Timestamp { seconds: -5, nanos: 0 })] {
        let mut stream = open(&api, &token, too_old).await;
        assert_eq!(next(&mut stream).await.unwrap().snapshot.unwrap().messages.len(), 1);
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_stream_needs_a_session_and_there_are_only_so_many() {
    let mut api = TestApi::new();
    let (user, _, token) = two_users(&api, "stream_collector");
    assert_eq!(refusal(api.client.stream_inbox(StreamInboxRequest::default()).await.map(|_| ())), (Code::Unauthenticated, "authentication_required".to_string()));
    assert_eq!(refusal(api.client.stream_inbox(with_token("nonsense", StreamInboxRequest::default())).await.map(|_| ())).0, Code::Unauthenticated);

    let mut streams = vec![];
    for _ in 0..8 {
        let mut stream = open(&api, &token, None).await;
        next(&mut stream).await.unwrap();
        streams.push(stream);
    }
    let one_more = api.client.stream_inbox(with_token(&token, StreamInboxRequest::default())).await.map(|_| ());
    assert_eq!(refusal(one_more), (Code::ResourceExhausted, "too_many_streams".to_string()));
    drop(streams);
    // Their places are free once the server has noticed.
    let mut tries = 0;
    while let Err(status) = api.client.stream_inbox(with_token(&token, StreamInboxRequest::default())).await.map(|_| ()) {
        assert_eq!(status.code(), Code::ResourceExhausted);
        tries += 1;
        assert!(tries < 100, "still full");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }

    delete(users::table.find(user.id)).execute(&mut api.conn()).unwrap();
    assert_eq!(refusal(api.client.stream_inbox(with_token(&token, StreamInboxRequest::default())).await.map(|_| ())).0, Code::Unauthenticated);
}
