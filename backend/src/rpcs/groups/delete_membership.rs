use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::validations::*;
use crate::schema::memberships;

pub fn delete_membership(
    request: Membership,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    validate_membership(&request, OperationType::Create)?;

    let group_id = request.group_id.to_db_id_or_err("group_id")?;
    let user_id = request.user_id.to_db_id_or_err("user_id")?;
    let (group, membership) =
        models::get_group_and_membership(group_id, Some(current_user.id), conn)?;

    let self_update = request.user_id == current_user.id.to_proto_id();
    if !self_update {
        validate_group_admin(&Some(current_user), &group, &membership.as_ref())?;
    }

    if self_update {
        match membership.as_ref() {
            Some(m) => {
                if m.group_moderation == Moderation::Rejected.to_string_moderation() {
                    return Err(Status::new(
                        Code::FailedPrecondition,
                        "cannot_delete_rejected_membership",
                    ));
                }
            }
            None => return Err(Status::new(Code::Internal, "data_error")),
        }
    }

    match diesel::delete(memberships::table)
        .filter(memberships::group_id.eq(group_id))
        .filter(memberships::user_id.eq(user_id))
        .get_result::<models::Membership>(conn)
        .optional()
    {
        // (The counts of whoever is gone now, which needn't be the caller.)
        Ok(deleted) => deleted.map_or(Ok(()), |m| m.update_related_counts(conn)),
        Err(_) => Err(Status::new(Code::Internal, "data_error")),
    }
}
