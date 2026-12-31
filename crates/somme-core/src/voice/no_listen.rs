//! A phone has no voice typing in Somme: its own keyboard has a microphone.
//! These stand in for the recorder, so the rest of the code is the same.

/// A recording in progress. There is never one on a phone.
pub struct Recording {
    never: std::convert::Infallible,
}

impl Recording {
    pub fn level(&self) -> f32 {
        match self.never {}
    }

    pub fn finish(self) -> Result<Vec<f32>, String> {
        match self.never {}
    }
}

pub fn start() -> Result<Recording, String> {
    Err("Use the microphone on the phone's keyboard.".to_owned())
}

pub fn pretend() -> Result<Recording, String> {
    start()
}
