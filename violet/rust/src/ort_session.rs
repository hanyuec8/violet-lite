// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.
//
// 공용 ONNX Runtime 환경 초기화, Exynos NPU(NNAPI) -> 기본 CPU(MLAS) 2단 라우팅
// 및 런타임 서킷 브레이커 모듈.
// (이전 XNNPACK CPU 최적화는 CPU 전용 모드 성능 하락으로 롤백됨)

use std::collections::{HashMap, HashSet};
use std::sync::{Mutex, OnceLock};

use ort::execution_providers::cpu::CPUExecutionProvider;
use ort::execution_providers::nnapi::NNAPIExecutionProvider;
use ort::session::Session;
use ort::session::builder::GraphOptimizationLevel;

use crate::device_probe_core::probe_ort_nnapi_cached;

pub(crate) const DEFAULT_CPU_INTRA_THREADS: usize = 4;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum SessionProfile {
    /// 고정 입력 Shape 비전 모델 (ComicDetector 1x3x640x640, MangaOcr Encoder 1x3x224x224)
    /// Samsung Exynos NPU(NNAPI) -> CPU(MLAS)
    VisionStatic,
    /// 가변 입력 Shape 비전 모델, 자기회귀 디코더 및 시퀀스 NMT 모델 (기본 CPU MLAS)
    StandardCpu,
}

impl SessionProfile {
    pub(crate) fn as_str(self) -> &'static str {
        match self {
            SessionProfile::VisionStatic => "vision_static",
            SessionProfile::StandardCpu => "standard_cpu",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum OrtBackendTier {
    NnapiExynos,
    NnapiExynosCompat,
    Cpu,
}

impl OrtBackendTier {
    pub(crate) fn as_str(self) -> &'static str {
        match self {
            OrtBackendTier::NnapiExynos => "nnapi_exynos",
            OrtBackendTier::NnapiExynosCompat => "nnapi_exynos_compat",
            OrtBackendTier::Cpu => "cpu",
        }
    }
}

#[derive(Debug, Clone)]
pub(crate) struct OrtModelRuntimeEntry {
    pub model_tag: String,
    pub profile: String,
    pub active_backend: String,
    pub fallback_reason: String,
    pub nnapi_blacklisted: bool,
}

#[derive(Default)]
struct OrtRuntimeRegistry {
    entries: HashMap<String, OrtModelRuntimeEntry>,
    nnapi_blacklist: HashSet<String>,
}

static ORT_ENV_INIT: OnceLock<Result<(), String>> = OnceLock::new();
static ORT_REGISTRY: OnceLock<Mutex<OrtRuntimeRegistry>> = OnceLock::new();

fn registry_mutex() -> &'static Mutex<OrtRuntimeRegistry> {
    ORT_REGISTRY.get_or_init(|| Mutex::new(OrtRuntimeRegistry::default()))
}

pub(crate) fn ensure_ort_initialized() -> Result<(), String> {
    ORT_ENV_INIT
        .get_or_init(|| {
            let lib_name = if cfg!(target_os = "android") {
                "libonnxruntime.so"
            } else if cfg!(target_os = "windows") {
                "onnxruntime.dll"
            } else if cfg!(target_os = "macos") {
                "libonnxruntime.dylib"
            } else {
                "libonnxruntime.so"
            };
            ort::init_from(lib_name)
                .commit()
                .map(|_| ())
                .map_err(|e| format!("ORT 동적 로드 실패 ({lib_name}): {e}"))
        })
        .clone()
}

pub(crate) fn select_ep_tiers(
    profile: SessionProfile,
    is_exynos_npu: bool,
    nnapi_blacklisted: bool,
) -> Vec<OrtBackendTier> {
    match profile {
        SessionProfile::VisionStatic if is_exynos_npu && !nnapi_blacklisted => {
            vec![
                OrtBackendTier::NnapiExynos,
                OrtBackendTier::NnapiExynosCompat,
                OrtBackendTier::Cpu,
            ]
        }
        SessionProfile::VisionStatic | SessionProfile::StandardCpu => {
            vec![OrtBackendTier::Cpu]
        }
    }
}

fn is_nnapi_blacklisted(model_tag: &str) -> bool {
    registry_mutex()
        .lock()
        .map(|g| g.nnapi_blacklist.contains(model_tag))
        .unwrap_or(false)
}

pub(crate) fn mark_nnapi_runtime_failed(model_tag: &str, reason: &str) {
    if let Ok(mut g) = registry_mutex().lock() {
        g.nnapi_blacklist.insert(model_tag.to_string());
        if let Some(entry) = g.entries.get_mut(model_tag) {
            entry.nnapi_blacklisted = true;
            entry.fallback_reason = format!("runtime_error: {reason}");
        }
    }
}

fn record_runtime_entry(
    model_tag: &str,
    profile: SessionProfile,
    tier: OrtBackendTier,
    fallback_reason: String,
    nnapi_blacklisted: bool,
) {
    if let Ok(mut g) = registry_mutex().lock() {
        let kept_reason = if fallback_reason.is_empty() {
            g.entries
                .get(model_tag)
                .map(|e| e.fallback_reason.clone())
                .unwrap_or_default()
        } else {
            fallback_reason
        };
        g.entries.insert(
            model_tag.to_string(),
            OrtModelRuntimeEntry {
                model_tag: model_tag.to_string(),
                profile: profile.as_str().to_string(),
                active_backend: tier.as_str().to_string(),
                fallback_reason: kept_reason,
                nnapi_blacklisted,
            },
        );
    }
}

pub(crate) fn snapshot_runtime_entries() -> Vec<OrtModelRuntimeEntry> {
    let Ok(g) = registry_mutex().lock() else {
        return Vec::new();
    };
    let mut items: Vec<OrtModelRuntimeEntry> = g.entries.values().cloned().collect();
    items.sort_by(|a, b| a.model_tag.cmp(&b.model_tag));
    items
}

pub(crate) struct OrtBuiltSession {
    pub session: Session,
    pub backend: String,
}

fn try_build_tier(path: &str, tier: OrtBackendTier) -> Result<Session, String> {
    let builder = Session::builder()
        .map_err(|e| format!("ORT SessionBuilder 생성 실패: {e}"))?
        .with_optimization_level(GraphOptimizationLevel::Level3)
        .map_err(|e| format!("ORT 최적화 레벨 설정 실패: {e}"))?
        .with_intra_threads(DEFAULT_CPU_INTRA_THREADS)
        .map_err(|e| format!("ORT 스레드 설정 실패: {e}"))?;

    let configured = match tier {
        OrtBackendTier::NnapiExynos => builder
            .with_execution_providers([
                NNAPIExecutionProvider::default()
                    .with_fp16(true)
                    .with_disable_cpu(true)
                    .build()
                    .error_on_failure(),
                CPUExecutionProvider::default()
                    .with_arena_allocator(true)
                    .build(),
            ])
            .map_err(|e| format!("ORT NNAPI(strict) EP 등록 실패: {e}"))?,
        OrtBackendTier::NnapiExynosCompat => builder
            .with_execution_providers([
                NNAPIExecutionProvider::default()
                    .with_fp16(false)
                    .build()
                    .error_on_failure(),
                CPUExecutionProvider::default()
                    .with_arena_allocator(true)
                    .build(),
            ])
            .map_err(|e| format!("ORT NNAPI(fp32 compat) EP 등록 실패: {e}"))?,
        OrtBackendTier::Cpu => builder
            .with_execution_providers([CPUExecutionProvider::default()
                .with_arena_allocator(true)
                .build()])
            .map_err(|e| format!("ORT CPU EP 설정 실패: {e}"))?,
    };

    configured
        .commit_from_file(path)
        .map_err(|e| format!("ONNX 모델 로드 실패 ({}, {path}): {e}", tier.as_str()))
}

pub(crate) fn build_session_with_profile(
    model_tag: &str,
    path: &str,
    profile: SessionProfile,
) -> Result<OrtBuiltSession, String> {
    ensure_ort_initialized()?;

    let nnapi = probe_ort_nnapi_cached();
    let blacklisted = is_nnapi_blacklisted(model_tag);
    let tiers = select_ep_tiers(profile, nnapi.is_exynos_npu, blacklisted);

    let mut last_err = String::new();
    let mut fallback_reasons = Vec::new();
    for tier in tiers {
        match try_build_tier(path, tier) {
            Ok(session) => {
                let reason = fallback_reasons.join(" -> ");
                record_runtime_entry(model_tag, profile, tier, reason, blacklisted);
                return Ok(OrtBuiltSession {
                    session,
                    backend: tier.as_str().to_string(),
                });
            }
            Err(e) => {
                fallback_reasons.push(format!("{}: {e}", tier.as_str()));
                last_err = e;
            }
        }
    }

    Err(last_err)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_select_ep_tiers_exynos_vs_generic() {
        assert_eq!(
            select_ep_tiers(SessionProfile::VisionStatic, true, false),
            vec![
                OrtBackendTier::NnapiExynos,
                OrtBackendTier::NnapiExynosCompat,
                OrtBackendTier::Cpu
            ]
        );
        assert_eq!(
            select_ep_tiers(SessionProfile::VisionStatic, true, true),
            vec![OrtBackendTier::Cpu]
        );
        assert_eq!(
            select_ep_tiers(SessionProfile::VisionStatic, false, false),
            vec![OrtBackendTier::Cpu]
        );
        assert_eq!(
            select_ep_tiers(SessionProfile::StandardCpu, true, false),
            vec![OrtBackendTier::Cpu]
        );
    }

    #[test]
    fn test_circuit_breaker_blacklists_model_tag() {
        let tag = "test_circuit_breaker_vision";
        assert!(!is_nnapi_blacklisted(tag));
        mark_nnapi_runtime_failed(tag, "simulated HAL fault");
        assert!(is_nnapi_blacklisted(tag));
    }
}
