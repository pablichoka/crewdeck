//! Errores del contrato y códigos de salida (contracts/v1.md, «Códigos de salida»).

use crate::contract::ErrorBody;

#[derive(thiserror::Error, Debug, Clone, PartialEq, Eq)]
pub enum Error {
    #[error("{0}")]
    Internal(String),
    #[error("{0}")]
    BackendFailed(String),
    #[error("{0}")]
    Usage(String),
    #[error("crewdeck no se ejecuta como root ni con sudo: usa tu usuario")]
    RunAsRoot,
    #[error("{0}")]
    NeedsPrivileges(String),
    #[error("{0}")]
    UnsupportedOnPlatform(String),
    #[error("{0}")]
    NotImplemented(String),
    #[error("{0}")]
    BackendUnavailable(String),
    #[error("{0}")]
    CoreIntegrityFailed(String),
    #[error("{0}")]
    CoreIncompatible(String),
    #[error("falla la prueba de humo en el paso {step}: {detail}")]
    CoreSmokeFailed { step: String, detail: String },
    #[error("{0}")]
    CoreSourceUnavailable(String),
    #[error("{0}")]
    CorePackageNotFound(String),
    #[error("no hay versión anterior a la que volver")]
    CoreNoPrevious,
    #[error("otra operación de core está en curso")]
    CoreBusy,
    #[error("{0}")]
    CoreCredentialsInvalid(String),
    #[error("{0}")]
    AppNotFound(String),
    #[error("{0}")]
    AppProtected(String),
    #[error("{0}")]
    AppRunning(String),
    /// Parada por SIGTERM/SIGINT; el valor es el código de salida (143 o 130).
    #[error("operación cancelada")]
    Cancelled(i32),
}

impl Error {
    /// Nombre estable en snake_case (`error.kind` del contrato).
    pub fn kind(&self) -> &'static str {
        match self {
            Error::Internal(_) => "internal",
            Error::BackendFailed(_) => "backend_failed",
            Error::Usage(_) => "usage",
            Error::RunAsRoot => "run_as_root",
            Error::NeedsPrivileges(_) => "needs_privileges",
            Error::UnsupportedOnPlatform(_) => "unsupported_on_platform",
            Error::NotImplemented(_) => "not_implemented",
            Error::BackendUnavailable(_) => "backend_unavailable",
            Error::CoreIntegrityFailed(_) => "core_integrity_failed",
            Error::CoreIncompatible(_) => "core_incompatible",
            Error::CoreSmokeFailed { .. } => "core_smoke_failed",
            Error::CoreSourceUnavailable(_) => "core_source_unavailable",
            Error::CorePackageNotFound(_) => "core_package_not_found",
            Error::CoreNoPrevious => "core_no_previous",
            Error::CoreBusy => "core_busy",
            Error::CoreCredentialsInvalid(_) => "core_credentials_invalid",
            Error::AppNotFound(_) => "app_not_found",
            Error::AppProtected(_) => "app_protected",
            Error::AppRunning(_) => "app_running",
            Error::Cancelled(_) => "cancelled",
        }
    }

    /// 6 a 9 están reservados para `core` y `doctor`; 8 y 9 no son errores (los da `doctor`).
    pub fn exit_code(&self) -> i32 {
        match self {
            Error::Internal(_) | Error::BackendFailed(_) => 1,
            Error::Usage(_) | Error::RunAsRoot => 2,
            Error::NeedsPrivileges(_) => 3,
            Error::UnsupportedOnPlatform(_) | Error::NotImplemented(_) => 4,
            Error::BackendUnavailable(_) => 5,
            Error::CoreIntegrityFailed(_)
            | Error::CoreIncompatible(_)
            | Error::CoreSmokeFailed { .. } => 6,
            Error::CoreSourceUnavailable(_)
            | Error::CorePackageNotFound(_)
            | Error::CoreNoPrevious
            | Error::CoreBusy
            | Error::CoreCredentialsInvalid(_) => 7,
            Error::AppNotFound(_) | Error::AppProtected(_) | Error::AppRunning(_) => 10,
            Error::Cancelled(code) => *code,
        }
    }

    pub fn body(&self) -> ErrorBody {
        ErrorBody {
            kind: self.kind().to_string(),
            message: self.to_string(),
        }
    }
}

/// P-10: se llama antes de cualquier subcomando.
pub fn refuse_root_for(euid: u32) -> Result<(), Error> {
    if euid == 0 {
        Err(Error::RunAsRoot)
    } else {
        Ok(())
    }
}

pub fn current_euid() -> u32 {
    // SAFETY: geteuid no tiene precondiciones ni puede fallar.
    unsafe { libc::geteuid() }
}
