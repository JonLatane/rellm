mod get_sync_destinations;
pub use get_sync_destinations::get_sync_destinations;

mod create_sync_destination;
pub use create_sync_destination::{create_sync_destination, create_sync_destination_at};

mod update_sync_destination;
pub use update_sync_destination::{update_sync_destination, update_sync_destination_at};

mod delete_sync_destination;
pub use delete_sync_destination::delete_sync_destination;
