use super::OperationType;
use super::{validate_email, validate_phone, validate_username};
use tonic::{Code, Status};

use crate::marshaling::*;
use crate::protos::*;

pub fn validate_user(user: &User) -> Result<(), Status> {
    validate_username(&user.username)?;
    match user.email.to_owned() {
        Some(e) => validate_email(&e.value)?,
        None => {}
    }
    match user.phone.to_owned() {
        Some(p) => validate_phone(&p.value)?,
        None => {}
    }
    user.avatar
        .as_ref()
        .map(|a| &a.id)
        .to_db_opt_id_or_err("avatar_media_id")?;
    match user.visibility.to_proto_visibility().unwrap_or(Visibility::Unknown) {
        Visibility::Unknown => return Err(Status::new(Code::NotFound, "invalid_visibility")),
        _ => (),
    };
    match user.default_follow_moderation.to_proto_moderation().unwrap_or(Moderation::Unknown) {
        Moderation::Pending | Moderation::Unmoderated => (),
        _ => {
            return Err(Status::new(
                Code::NotFound,
                "invalid_default_follow_moderation",
            ))
        }
    };
    // Unset (`MODERATION_UNKNOWN`) means "leave it alone" -- see `update_user`.
    match user.friend_tag_moderation() {
        Moderation::Unknown | Moderation::Pending | Moderation::Unmoderated => (),
        _ => {
            return Err(Status::new(
                Code::InvalidArgument,
                "invalid_friend_tag_moderation",
            ))
        }
    };
    for permission in user.permissions.to_proto_permissions() {
        match permission {
            Permission::Unknown => {
                return Err(Status::new(
                    Code::NotFound,
                    format!("invalid_permission_{}", permission.as_str_name()),
                ))
            }
            _ => (),
        };
    }
    Ok(())
}

pub fn validate_follow(follow: &Follow, validation_type: OperationType) -> Result<(), Status> {
    follow.user_id.to_db_id_or_err("user_id")?;
    follow.target_user_id.to_db_id_or_err("target_user_id")?;
    if follow.user_id == follow.target_user_id {
        return Err(Status::new(
            Code::InvalidArgument,
            "user_cannot_follow_themselves",
        ));
    }
    match validation_type {
        OperationType::Update => {
            match follow.target_user_moderation.to_proto_moderation().unwrap_or(Moderation::Unknown) {
                Moderation::Approved | Moderation::Rejected => {}
                _ => {
                    return Err(Status::new(
                        Code::Internal,
                        "invalid_target_user_moderation",
                    ))
                }
            };
        }
        _ => (),
    }
    Ok(())
}
