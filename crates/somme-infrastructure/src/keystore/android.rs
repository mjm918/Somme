//! Android's key store, through `Keys.kt`: that is the only place a phone
//! locks something where no other app gets at it.

use std::sync::OnceLock;

use jni::objects::{Global, JClass, JObject, JString, JValue};
use jni::{Env, JavaVM, jni_sig, jni_str};
use somme_application::ports::CryptoError;
use zeroize::Zeroizing;

use super::Guard;

struct Java {
    vm: JavaVM,
    keys: Global<JClass<'static>>,
}

static JAVA: OnceLock<Java> = OnceLock::new();

/// Takes the app and its `Keys` from Android, before anything else runs.
/// Certificates are checked by the system from then on, which needs the app.
pub fn begin(env: &mut Env, app: JObject, keys: &JClass) -> jni::errors::Result<()> {
    rustls_platform_verifier::android::init_with_env(env, app)?;
    let java = Java { vm: env.get_java_vm()?, keys: env.new_global_ref(keys)? };
    let _ = JAVA.set(java);
    Ok(())
}

fn failed(err: impl std::fmt::Display) -> CryptoError {
    CryptoError::KeyStore(err.to_string())
}

/// Calls into `Keys` from whichever thread this is.
fn ask<T>(what: impl FnOnce(&mut Env, &JClass) -> jni::errors::Result<T>) -> Result<T, CryptoError> {
    let java = JAVA.get().ok_or_else(|| failed("The app has not started yet."))?;
    java.vm.attach_current_thread(|env| what(env, &java.keys)).map_err(failed)
}

/// Shows the phone's question for a finger or a face when the secret was
/// kept with [`Guard::Person`]. A "no" there is an error, like any other.
pub fn read(user: &str) -> Result<Option<Zeroizing<String>>, CryptoError> {
    ask(|env, keys| {
        let name = env.new_string(user)?;
        let got = env.call_static_method(keys, jni_str!("read"), jni_sig!((JString) -> JString), &[JValue::Object(&name)])?.l()?;
        if got.is_null() {
            return Ok(None);
        }
        let text = env.cast_local::<JString>(got)?;
        Ok(Some(Zeroizing::new(text.try_to_string(env)?)))
    })
}

pub fn write(user: &str, secret: &str, guard: Guard) -> Result<(), CryptoError> {
    ask(|env, keys| {
        let (name, secret) = (env.new_string(user)?, env.new_string(secret)?);
        let given = [JValue::Object(&name), JValue::Object(&secret), JValue::Bool(guard == Guard::Person)];
        env.call_static_method(keys, jni_str!("write"), jni_sig!((JString, JString, jboolean) -> void), &given)?.v()
    })
}

pub fn delete(user: &str) -> Result<(), CryptoError> {
    ask(|env, keys| {
        let name = env.new_string(user)?;
        env.call_static_method(keys, jni_str!("delete"), jni_sig!((JString) -> void), &[JValue::Object(&name)])?.v()
    })
}
