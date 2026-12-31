# Only the core calls these, which the shrinker can't see.
-keep, includedescriptorclasses class org.rustls.platformverifier.** { *; }
-keep class app.somme.phone.Keys { *; }
