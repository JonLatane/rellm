//! Gives a user a permission, or takes it away.

use diesel::*;

use crate::marshaling::{ToProtoId, ToProtoPermission, ALL_PERMISSIONS};
use crate::models;
use crate::protos::Permission;
use crate::schema::users;

#[derive(Debug, PartialEq)]
pub struct Change {
    pub username: String,
    pub permission: Permission,
    pub on: bool,
}

impl Change {
    /// From the command's arguments (without its own name), or what is wrong with them.
    pub fn parse(args: &[String]) -> Result<Change, String> {
        let [username, permission, status] = args else {
            return Err("Invalid number of arguments.".to_string());
        };
        let permission = permission.to_proto_permission().ok_or(format!("Invalid permission: {}.", permission))?;
        let on = match status.as_str() {
            "on" | "true" => true,
            "off" | "false" => false,
            _ => return Err(format!("Invalid status: {}.", status)),
        };
        Ok(Change { username: username.clone(), permission, on })
    }
}

/// Returns whether the user has just what was asked for now.
pub fn run(change: &Change, conn: &mut PgConnection) -> bool {
    let permission = change.permission.as_str_name();
    log::info!("Setting '{}' permission to '{}'.", permission, change.on);
    let mut user = match users::table
        .select(models::USER_COLUMNS)
        .filter(users::username.eq(&change.username))
        .first::<models::User>(conn)
    {
        Ok(user) => user,
        Err(_) => {
            log::info!("Could not find user.");
            return false;
        }
    };
    log::info!("Found user with ID {}/{}.", user.id.to_proto_id(), user.id);

    let mut perms: Vec<String> = match serde_json::from_value(user.permissions.to_owned()) {
        Ok(it) => it,
        Err(_) => {
            log::info!("Could not deserialize permissions.");
            return false;
        }
    };
    log::info!("Initial permissions: {:?}", perms);
    perms.retain(|p| p != permission);
    if change.on {
        perms.push(permission.to_owned());
    }
    log::info!("Updated permissions: {:?}", perms);
    user.permissions = perms.into();
    diesel::update(users::table.filter(users::id.eq(user.id)))
        .set(&user)
        .execute(conn)
        .expect("Failed to update the user");
    log::info!("Updated user {}.", user.id);
    true
}

pub fn help() -> String {
    format!(
        "This tool sets permissions for Rellm users.\n\
         Usage:      set_permission <username> <permission> <status>\n\
         Example:    set_permission jon admin off\n\
         Statuses:   on|off|true|false\n\
         Permissions (case insensitive): \n * {}",
        ALL_PERMISSIONS
            .map(|p| p.as_str_name().to_ascii_lowercase())
            .join("\n * ")
    )
}
