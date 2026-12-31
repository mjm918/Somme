mod auth;
mod connect;
mod exec;
mod forward;
mod handler;
mod hooks;
mod kept;
mod search;
mod sftp;
mod shell;
mod sudo;

use std::sync::Arc;
use std::time::Duration;

use async_trait::async_trait;
use somme_application::ports::{
    ConnectContext, ConnectPlan, ForwardSpec, GatewayError, OutputSink, RemoteFs, ScriptOutput, ServerShell,
    SshGateway, StopNotifier, Terminal, Tunnel,
};

pub use crate::ssh::connect::squeeze;
use crate::ssh::connect::Connection;
use crate::ssh::handler::RemoteForwards;

#[derive(Debug, Default, Clone, Copy)]
pub struct RusshGateway;

#[async_trait]
impl SshGateway for RusshGateway {
    async fn shell(
        &self,
        plan: ConnectPlan,
        ctx: ConnectContext,
        shell: ServerShell<'_>,
        sink: Arc<dyn OutputSink>,
    ) -> Result<Arc<dyn Terminal>, GatewayError> {
        let conn = Connection::open(&plan, &ctx, RemoteForwards::default()).await?;
        Ok(Arc::new(shell::SshTerminal::start(conn, &plan, &ctx, shell, sink).await?))
    }

    async fn end_kept(&self, plan: ConnectPlan, ctx: ConnectContext, kept: &str) -> Result<(), GatewayError> {
        let conn = Connection::open(&plan, &ctx, RemoteForwards::default()).await?;
        let done = kept::end(&conn, kept).await;
        conn.disconnect().await;
        done
    }

    async fn sftp(
        &self,
        plan: ConnectPlan,
        ctx: ConnectContext,
    ) -> Result<Arc<dyn RemoteFs>, GatewayError> {
        let conn = Connection::open(&plan, &ctx, RemoteForwards::default()).await?;
        Ok(Arc::new(sftp::SftpFs::start(conn).await?))
    }

    async fn forward(
        &self,
        plan: ConnectPlan,
        ctx: ConnectContext,
        spec: ForwardSpec,
        on_stop: StopNotifier,
    ) -> Result<Arc<dyn Tunnel>, GatewayError> {
        let remote_forwards = RemoteForwards::default();
        let conn = Connection::open(&plan, &ctx, remote_forwards.clone()).await?;
        Ok(Arc::new(
            forward::SshTunnel::start(conn, remote_forwards, spec, on_stop).await?,
        ))
    }

    async fn run_script(
        &self,
        plan: ConnectPlan,
        ctx: ConnectContext,
        script: &str,
        timeout: Duration,
        limit: usize,
    ) -> Result<ScriptOutput, GatewayError> {
        let conn = Connection::open(&plan, &ctx, RemoteForwards::default()).await?;
        let out = exec::run(&conn, script, timeout, limit).await;
        conn.disconnect().await;
        out
    }
}

pub(crate) fn connection_error(err: impl std::fmt::Display) -> GatewayError {
    GatewayError::Connection(err.to_string())
}

pub(crate) fn session_error(err: impl std::fmt::Display) -> GatewayError {
    GatewayError::Session(err.to_string())
}
