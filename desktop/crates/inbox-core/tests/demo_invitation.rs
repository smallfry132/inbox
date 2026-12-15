// The demo's invitation parses, and quickly: a hang here left the desktop reader blank.
#[test]
fn demo_invitation_parses() {
    let mail = inbox_core::demo::mails().into_iter().find(|m| m.calendar.is_some()).expect("a demo invitation");
    let started = std::time::Instant::now();
    let invite = inbox_core::dates::invitation::Invitation::parse(mail.calendar.as_deref().unwrap(), chrono_tz::Tz::UTC);
    assert!(started.elapsed().as_secs() < 2, "parsing took {:?}", started.elapsed());
    let invite = invite.expect("parsed");
    assert_eq!(invite.title, "Design review");
    assert!(invite.wants_answer("alexrivera.mail@gmail.example"));
}
