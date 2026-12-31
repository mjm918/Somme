//! What Android calls by itself: `MainActivity.kt` hands over the app before
//! any of Somme runs.

use std::sync::OnceLock;

use jni::errors::{Error, ThrowRuntimeExAndDefault};
use jni::objects::{Global, JClass, JObject};
use jni::{jni_mangle, EnvUnowned};
use somme_core::phone::{give_app_to_keys, give_app_to_network};

/// The app, for as long as it runs.
static APP: OnceLock<Global<JObject<'static>>> = OnceLock::new();

#[jni_mangle("app.somme.phone.MainActivity")]
pub fn begin<'a>(mut env: EnvUnowned<'a>, _activity: JObject<'a>, app: JObject<'a>, keys: JClass<'a>) {
    env.with_env(|env| -> Result<(), Error> {
        // Android can make its page anew while the app goes on.
        if APP.get().is_some() {
            return Ok(());
        }
        let kept = env.new_global_ref(&app)?;
        give_app_to_keys(env, app, &keys)?;
        let vm = env.get_java_vm()?;
        let app = APP.get_or_init(|| kept);
        // SAFETY: Android has one Java VM for as long as the process lives,
        // and `APP` holds on to the app as long. This runs once: pages are
        // made on the main thread, and `APP` is set from here on.
        unsafe { give_app_to_network(vm.get_raw().cast(), app.as_raw().cast()) };
        Ok(())
    })
    .resolve::<ThrowRuntimeExAndDefault>();
}
