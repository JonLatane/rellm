use prost_wkt_types::Timestamp;
use std::time::{SystemTime, UNIX_EPOCH};
use tonic::{Code, Status};

pub trait ToProtoTime {
    /// In whole seconds, as every time in the API has always been.
    fn to_proto(&self) -> Timestamp;
    /// With the fraction of a second, for a time that clients order separately fetched items by: two of them made within one
    /// second would otherwise tie.
    fn to_precise_proto(&self) -> Timestamp;
}
impl ToProtoTime for SystemTime {
    fn to_proto(&self) -> Timestamp {
        Timestamp {
            seconds: self.duration_since(UNIX_EPOCH).unwrap().as_secs() as i64,
            nanos: 0,
        }
    }

    fn to_precise_proto(&self) -> Timestamp {
        let since_epoch = self.duration_since(UNIX_EPOCH).unwrap();
        Timestamp { seconds: since_epoch.as_secs() as i64, nanos: since_epoch.subsec_nanos() as i32 }
    }
}

pub trait ToDbTime {
    fn to_db(&self) -> SystemTime;
}

impl ToDbTime for Timestamp {
    fn to_db(&self) -> SystemTime {
        UNIX_EPOCH + std::time::Duration::from_secs(self.seconds as u64)
    }
}

pub trait ToDbOptTime {
    fn to_db(&self) -> Result<SystemTime, Status>;
}

impl ToDbOptTime for Option<Timestamp> {
    fn to_db(&self) -> Result<SystemTime, Status> {
        let result = self
            .as_ref()
            .ok_or(Status::new(
                Code::InvalidArgument,
                format!("invalid_timestamp:_{:?}", self),
            ))?
            .to_db();
        Ok(result)
    }
}
