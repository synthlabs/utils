use std::{
    collections::HashSet,
    fs::{self, File},
    io::{self, Read},
    panic::{catch_unwind, AssertUnwindSafe},
    path::Path,
    sync::Arc,
};

use fxtranslate::{engine::Engine, spm::SpmVocab, weights::Weights};

use sha2::{Digest, Sha256};

mod decoder;

use self::decoder::TargetDecoder;
use crate::{CoreOptions, ModelDescriptor, Sha256Digest, TranslationError};

pub(crate) trait InferenceEngine: Send + Sync {
    fn encode_source(&self, text: &str) -> Vec<u32>;
    fn translate_batch(
        &self,
        texts: &[&str],
        sentences: &[Vec<u32>],
    ) -> Result<Vec<String>, String>;
}

pub(crate) trait EngineLoader: Send + Sync {
    fn load(
        &self,
        descriptor: &ModelDescriptor,
        options: CoreOptions,
    ) -> Result<Arc<dyn InferenceEngine>, String>;
}

pub(crate) fn backend_call<T>(
    stage: &str,
    call: impl FnOnce() -> Result<T, String>,
) -> Result<T, String> {
    catch_unwind(AssertUnwindSafe(call)).unwrap_or_else(|payload| {
        let detail = payload
            .downcast_ref::<String>()
            .map(String::as_str)
            .or_else(|| payload.downcast_ref::<&str>().copied())
            .unwrap_or("non-string panic payload");
        Err(format!("backend panicked during {stage}: {detail}"))
    })
}

pub(crate) fn canonical_descriptor(
    descriptor: &ModelDescriptor,
) -> Result<ModelDescriptor, TranslationError> {
    let mut resolved = descriptor.clone();
    for artifact in [
        &mut resolved.model,
        &mut resolved.source_tokenizer,
        &mut resolved.target_tokenizer,
    ] {
        artifact.path =
            artifact
                .path
                .canonicalize()
                .map_err(|error| TranslationError::FileAccess {
                    path: artifact.path.clone(),
                    detail: error.to_string(),
                })?;
    }
    Ok(resolved)
}

pub(crate) fn verify_artifacts(descriptor: &ModelDescriptor) -> Result<(), TranslationError> {
    let mut checked = HashSet::new();
    for artifact in [
        &descriptor.model,
        &descriptor.source_tokenizer,
        &descriptor.target_tokenizer,
    ] {
        if !checked.insert((&artifact.path, artifact.sha256)) {
            continue;
        }
        let verify = || -> io::Result<Sha256Digest> {
            let mut file = File::open(&artifact.path)?;
            if !file.metadata()?.is_file() {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidInput,
                    "not a regular file",
                ));
            }
            let mut digest = Sha256::new();
            let mut buffer = [0_u8; 64 * 1024];
            loop {
                let count = file.read(&mut buffer)?;
                if count == 0 {
                    break;
                }
                digest.update(&buffer[..count]);
            }
            Ok(Sha256Digest::from_bytes(digest.finalize().into()))
        };
        let actual = verify().map_err(|error| TranslationError::FileAccess {
            path: artifact.path.clone(),
            detail: error.to_string(),
        })?;
        if actual != artifact.sha256 {
            return Err(TranslationError::ChecksumMismatch {
                path: artifact.path.clone(),
                expected: artifact.sha256,
                actual,
            });
        }
    }
    Ok(())
}

pub(crate) struct FxLoader;

impl EngineLoader for FxLoader {
    fn load(
        &self,
        descriptor: &ModelDescriptor,
        options: CoreOptions,
    ) -> Result<Arc<dyn InferenceEngine>, String> {
        let source_bytes = read_vocab_bytes(&descriptor.source_tokenizer.path)?;
        let source = parse_vocab(&descriptor.source_tokenizer.path, &source_bytes)?;
        let shared = descriptor.target_tokenizer.path == descriptor.source_tokenizer.path;
        let target_bytes = if shared {
            None
        } else {
            Some(read_vocab_bytes(&descriptor.target_tokenizer.path)?)
        };
        let target_slice = target_bytes.as_deref().unwrap_or(&source_bytes);
        let target = parse_vocab(&descriptor.target_tokenizer.path, target_slice)?;
        let target_decoder = TargetDecoder::from_spm_bytes(target_slice)
            .map_err(|error| format!("{}: {error}", descriptor.target_tokenizer.path.display()))?;
        if target_decoder.len() != target.len() {
            return Err(format!(
                "{}: target decoder vocabulary size {} did not match tokenizer size {}",
                descriptor.target_tokenizer.path.display(),
                target_decoder.len(),
                target.len()
            ));
        }
        let weights = Weights::load_mmapped(&descriptor.model.path)?;
        let engine = Engine::new(weights, source, target).with_threads(options.threads);
        Ok(Arc::new(FxEngine {
            engine,
            target_decoder,
        }))
    }
}

fn read_vocab_bytes(path: &Path) -> Result<Vec<u8>, String> {
    fs::read(path).map_err(|error| format!("{}: {error}", path.display()))
}

#[cfg(test)]
fn load_vocab(path: &Path) -> Result<SpmVocab, String> {
    let bytes = read_vocab_bytes(path)?;
    parse_vocab(path, &bytes)
}

fn parse_vocab(path: &Path, bytes: &[u8]) -> Result<SpmVocab, String> {
    let vocab = SpmVocab::from_bytes(bytes);
    if vocab.is_empty() {
        return Err(format!("{}: tokenizer vocabulary is empty", path.display()));
    }
    if vocab.piece(vocab.eos_id()) != "</s>"
        || !(0..vocab.len()).any(|id| vocab.piece(id as u32) == "<unk>")
    {
        return Err(format!(
            "{}: tokenizer must contain EOS (</s>) and UNK (<unk>) pieces",
            path.display()
        ));
    }
    Ok(vocab)
}

struct FxEngine {
    engine: fxtranslate::engine::Engine,
    target_decoder: TargetDecoder,
}

impl InferenceEngine for FxEngine {
    fn encode_source(&self, text: &str) -> Vec<u32> {
        self.engine.src_ids(text)
    }

    fn translate_batch(
        &self,
        _texts: &[&str],
        sentences: &[Vec<u32>],
    ) -> Result<Vec<String>, String> {
        Ok(self
            .engine
            .greedy_batch(sentences)
            .iter()
            .map(|ids| self.target_decoder.decode(ids))
            .collect())
    }
}

#[cfg(test)]
mod tests;
