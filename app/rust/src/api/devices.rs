//! The user's other computers: their terminals here, and terminals there.

use flutter_rust_bridge::frb;

use super::app::{run, ApiError};
use crate::state;

/// One of the user's other computers.
pub struct DeviceDto {
    pub id: String,
    pub name: String,
    /// `macos`, `linux` or `windows`.
    pub os: String,
    /// When Somme last ran there, in seconds since 1970.
    pub seen: i64,
}

/// A terminal another computer has open here.
pub struct VisitDto {
    pub id: u64,
    pub device: String,
    /// When it opened, in seconds since 1970.
    pub since: i64,
    /// The terminal here that it joined. None when it opened its own.
    pub tab: Option<u64>,
}

/// A terminal open on another of the user's computers.
pub struct OpenTabDto {
    pub id: u64,
    /// The name its tab was given there.
    pub name: Option<String>,
    /// Its folder.
    pub title: String,
    /// What runs in it now.
    pub doing: Option<String>,
    /// The server it is on, if it is on one.
    pub server: Option<String>,
}

pub struct OpenTabsDto {
    /// The person there has to say yes first, and was not asked.
    pub asks: bool,
    pub tabs: Vec<OpenTabDto>,
}

/// Everything about this computer and the others, to show at once.
pub struct DevicesDto {
    /// This computer's name, as the others see it.
    pub this_name: String,
    /// Other computers may open terminals here.
    pub allowed: bool,
    /// The other computers of this account, whose seal opened here.
    pub others: Vec<DeviceDto>,
    /// Computers that need not ask again.
    pub approved: Vec<DeviceDto>,
    pub visits: Vec<VisitDto>,
}

fn dto(device: somme_core::devices::Device) -> DeviceDto {
    DeviceDto {
        id: device.id,
        name: device.name,
        os: device.os,
        seen: device.seen,
    }
}

fn read(devices: &somme_core::devices::Devices) -> DevicesDto {
    DevicesDto {
        this_name: devices.name().to_owned(),
        allowed: devices.allowed(),
        others: devices.list().into_iter().map(dto).collect(),
        approved: devices.approved().into_iter().map(dto).collect(),
        visits: devices
            .visits()
            .into_iter()
            .map(|visit| VisitDto {
                id: visit.id,
                device: visit.device,
                since: visit.since,
                tab: visit.tab,
            })
            .collect(),
    }
}

/// What is known now, without asking the account again.
#[frb(sync)]
pub fn devices_now() -> Result<DevicesDto, ApiError> {
    Ok(read(&state::app()?.services.devices))
}

/// Reads the account's list of computers again (it needs the vault open),
/// and writes this one down there.
pub async fn devices_refresh() -> Result<DevicesDto, ApiError> {
    let app = state::app()?;
    if state::test_mode() {
        return Ok(read(&app.services.devices));
    }
    let devices = app.services.devices.clone();
    run(async move {
        devices.refresh().await.map_err(|err| ApiError::new("failed", err.to_string()))?;
        Ok(read(&devices))
    })
    .await
}

/// Lets the user's other computers open terminals here, or stops that.
pub async fn devices_allow(allow: bool) -> Result<(), ApiError> {
    let app = state::app()?;
    if state::test_mode() {
        return Ok(());
    }
    let devices = app.services.devices.clone();
    run(async move {
        devices.set_allowed(allow).await.map_err(|err| ApiError::new("failed", err.to_string()))?;
        devices.refresh().await.map_err(|err| ApiError::new("failed", err.to_string()))
    })
    .await
}

/// The terminals open on another computer, to join one with
/// `term_open_joined`. Without `ask`, nobody there is bothered: when they
/// have to say yes first, the answer says so.
pub async fn devices_open_tabs(id: String, ask: bool) -> Result<OpenTabsDto, ApiError> {
    let devices = state::app()?.services.devices.clone();
    run(async move {
        let there = devices.open_there(&id, ask).await.map_err(|err| ApiError::new("failed", err.to_string()))?;
        Ok(match there {
            somme_core::devices::OpenThere::Asks => OpenTabsDto { asks: true, tabs: Vec::new() },
            somme_core::devices::OpenThere::Tabs(tabs) => OpenTabsDto {
                asks: false,
                tabs: tabs
                    .into_iter()
                    .map(|tab| OpenTabDto {
                        id: tab.id,
                        name: tab.name,
                        title: tab.title,
                        doing: tab.doing,
                        server: tab.server,
                    })
                    .collect(),
            },
        })
    })
    .await
}

/// For tests only: this app plays another computer of the same account too,
/// named `name`, over a link that never leaves this computer. Its open
/// terminals are the ones in this app. Gives its id.
pub async fn devices_test_twin(name: String) -> Result<String, ApiError> {
    if !state::test_mode() {
        return Err(ApiError::new("failed", "only for tests"));
    }
    let devices = state::app()?.services.devices.clone();
    run(async move {
        let twin = devices.twin(&name, open_tabs()).await.map_err(|err| ApiError::new("failed", err.to_string()))?;
        Ok(twin)
    })
    .await
}

/// The terminals open in this app, for the user's other computers.
pub(crate) fn open_tabs() -> somme_core::devices::OpenTabs {
    Box::new(|| {
        let Ok(app) = state::app() else { return Vec::new() };
        app.terminals.lock().iter().map(|(id, session)| (*id, session.clone())).collect()
    })
}

/// Makes a computer ask again next time it opens a terminal here.
#[frb(sync)]
pub fn devices_forget(id: String) -> Result<(), ApiError> {
    state::app()?
        .services
        .devices
        .forget(&id)
        .map_err(|err| ApiError::new("failed", err.to_string()))
}

/// Ends a terminal another computer has open here.
#[frb(sync)]
pub fn devices_end_visit(id: u64) {
    if let Ok(app) = state::app() {
        app.services.devices.end_visit(id);
    }
}
