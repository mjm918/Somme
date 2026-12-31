//! Which alerts this phone gets while Somme is put away. The user's
//! computers send them, through Somme's server and the phone's maker.

use somme_application::ports::PhoneAlerts;

use super::app::{run, ApiError};
use crate::state;

/// Has this phone get alerts, or changes which. `token` is what the phone's
/// system gave, and `trial` says that Somme did not come from the store.
pub async fn alerts_on(token: String, trial: bool, asks: bool, fails: bool, ends_after: Option<u32>) -> Result<(), ApiError> {
    let sync = state::app()?.services.sync.clone();
    let phone = PhoneAlerts { token, trial, asks, fails, ends_after };
    Ok(run(async move { sync.keep_phone(&phone).await }).await?)
}

/// This phone gets no more alerts.
pub async fn alerts_off(token: String) -> Result<(), ApiError> {
    let sync = state::app()?.services.sync.clone();
    Ok(run(async move { sync.forget_phone(&token).await }).await?)
}
