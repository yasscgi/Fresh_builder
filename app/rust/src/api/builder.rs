use builder_core::{solve_two_bone_ik, TwoBoneIkInput, Vec3};
use builder_io::{
    decode_fbx_scene, decode_gltf_scene, decode_stl_scene, detect_asset_format, inspect_scene_file,
    safe_repair_scene, validate_print_scene, write_3mf, write_binary_stl, AssetFormat,
    ImportReadiness,
};
use std::{collections::BTreeMap, sync::Mutex};

use builder_render::{GpuScene, RenderScene, ViewPreset, ViewportCamera, ViewportRenderer};
use flutter_rust_bridge::frb;

#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

#[derive(Clone, Debug)]
pub struct CoreStatus {
    pub name: String,
    pub bridge_version: String,
    pub design_version: u32,
    pub rig_profile: String,
}

#[derive(Clone, Copy, Debug)]
pub struct BridgeVec3 {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

#[derive(Clone, Copy, Debug)]
pub struct BridgeIkInput {
    pub root: BridgeVec3,
    pub mid: BridgeVec3,
    pub end: BridgeVec3,
    pub target: BridgeVec3,
    pub pole: BridgeVec3,
}

#[derive(Clone, Copy, Debug)]
pub struct BridgeIkResult {
    pub mid: BridgeVec3,
    pub end: BridgeVec3,
    pub upper_length: f32,
    pub lower_length: f32,
    pub clamped_distance: f32,
    pub reached_target: bool,
}

#[derive(Clone, Debug)]
pub struct GpuStatus {
    pub available: bool,
    pub name: String,
    pub backend: String,
    pub device_type: String,
    pub driver: String,
    pub driver_info: String,
    pub error: String,
}

#[derive(Clone, Debug)]
pub struct ViewportSmokeStatus {
    pub success: bool,
    pub width: u32,
    pub height: u32,
    pub gpu_name: String,
    pub backend: String,
    pub error: String,
}

#[derive(Clone, Copy, Debug)]
pub struct BridgeColor {
    pub r: f64,
    pub g: f64,
    pub b: f64,
    pub a: f64,
}

#[derive(Clone, Copy, Debug)]
pub struct BridgeCameraState {
    pub yaw: f32,
    pub pitch: f32,
    pub distance: f32,
    pub target_x: f32,
    pub target_y: f32,
    pub target_z: f32,
}

#[derive(Clone, Copy, Debug)]
pub struct BridgeViewportSize {
    pub width: u32,
    pub height: u32,
}

#[derive(Clone, Debug)]
pub struct BridgeJointScreenPoint {
    pub bone: String,
    pub parent: Option<String>,
    pub world: BridgeVec3,
    pub x: f32,
    pub y: f32,
    pub depth: f32,
    pub visible: bool,
}

#[derive(Clone, Debug)]
pub struct LocalAssetInfo {
    pub path: String,
    pub format: String,
    pub supported_for_import: bool,
}

#[derive(Clone, Debug)]
pub struct LocalSceneInfo {
    pub path: String,
    pub format: String,
    pub byte_len: u64,
    pub meters_per_unit: f32,
    pub skinned: bool,
    pub readiness: String,
}

#[derive(Clone, Debug)]
pub struct DecodedSceneInfo {
    pub mesh_count: u32,
    pub vertex_count: u64,
    pub index_count: u64,
    pub joint_count: u32,
    pub skinned_mesh_count: u32,
}

#[derive(Clone, Debug)]
pub struct NativeSceneStatus {
    pub scene_key: String,
    pub path: String,
    pub format: String,
    pub readiness: String,
    pub loaded_to_gpu: bool,
    pub mesh_count: u32,
    pub vertex_count: u64,
    pub index_count: u64,
    pub joint_count: u32,
    pub skinned_mesh_count: u32,
}

#[derive(Clone, Copy, Debug)]
pub enum BridgeViewPreset {
    Front,
    Back,
    Left,
    Right,
    Top,
    Bottom,
}

#[derive(Clone, Copy, Debug)]
pub struct BridgeScreenPoint {
    pub x: f32,
    pub y: f32,
    pub depth: f32,
    pub visible: bool,
}

#[derive(Clone, Debug)]
pub struct BridgePrintValidation {
    pub mesh_count: u32,
    pub triangle_count: u32,
    pub degenerate_triangles: u32,
    pub boundary_edges: u32,
    pub non_manifold_edges: u32,
    pub invalid_indices: u32,
    pub inconsistent_winding_edges: u32,
    pub connected_components: u32,
    pub size_x_millimeters: f32,
    pub size_y_millimeters: f32,
    pub size_z_millimeters: f32,
    pub watertight: bool,
}

#[derive(Clone, Debug)]
pub struct BridgeSafeRepairReport {
    pub removed_invalid_triangles: u32,
    pub removed_degenerate_triangles: u32,
    pub kept_triangles: u32,
    pub remaining_boundary_edges: u32,
    pub remaining_non_manifold_edges: u32,
    pub remaining_winding_edges: u32,
    pub remaining_shells: u32,
    pub watertight: bool,
}

#[derive(Clone, Debug)]
pub struct BridgeExportStatus {
    pub path: String,
    pub scene_count: u32,
    pub mesh_count: u32,
    pub triangle_count: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct BridgeSceneTransform {
    pub translation: BridgeVec3,
    pub rotation: BridgeVec3,
    pub scale: f32,
}

#[derive(Clone, Debug)]
pub struct BridgeMaterialSet {
    pub scene_key: String,
    pub name: String,
    pub color: u32,
    pub original_color: u32,
}

#[derive(Clone, Debug)]
pub struct BridgeViewportFrame {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

#[frb(opaque)]
pub struct NativeViewportSession {
    inner: Mutex<NativeViewportSessionInner>,
}

struct NativeViewportSessionInner {
    renderer: ViewportRenderer,
    camera: ViewportCamera,
    scenes: BTreeMap<String, GpuScene>,
    dark_background: bool,
}

fn runtime_trace(stage: &str) {
    use std::io::Write;
    if let Some(path) = std::env::var_os("FRESHBUILDER_RUNTIME_LOG") {
        if let Ok(mut file) = std::fs::OpenOptions::new().create(true).append(true).open(path) {
            let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default();
            let _ = writeln!(file, "{}.{:03} Rust: {}", now.as_secs(), now.subsec_millis(), stage);
        }
    }
}

impl NativeViewportSessionInner {
    fn fit_first_scene(&mut self, scene: &RenderScene, gpu_scene: &GpuScene) {
        if !self.scenes.is_empty() { return; }
        let (w, h) = self.renderer.size();
        // FBX skin matrices can move the mesh far from its raw bind-pose bounds.
        // Fit the actual deformed world-space geometry used by the renderer.
        match gpu_scene.baked_current_scene() {
            Ok(baked) if !baked.meshes.is_empty() => fit_camera_to_geometry(&mut self.camera, &baked, w as f32 / h.max(1) as f32),
            _ => fit_camera_to_geometry(&mut self.camera, scene, w as f32 / h.max(1) as f32),
        }
    }

    fn render_frame(&self) {
        let (width, height) = self.renderer.size();
        let aspect = width as f32 / height.max(1) as f32;
        let view_projection = self.camera.view_projection(aspect);
        let scenes: Vec<&GpuScene> = self.scenes.values().collect();

        self.renderer.render_scenes(
            &scenes,
            view_projection,
            if self.dark_background { [0.018,0.022,0.031,1.0] } else { [0.82,0.85,0.90,1.0] },
        );
    }

    fn publish_frame(&self) -> Result<(), String> {
        if !crate::frame_bridge::capture_enabled() {
            return Ok(());
        }
        let (width, height) = self.renderer.size();
        let rgba = self.renderer.read_rgba8()?;
        crate::frame_bridge::publish(width, height, rgba);
        Ok(())
    }
}

pub fn core_status() -> CoreStatus {
    CoreStatus {
        name: "Fresh Builder Native Core".to_owned(),
        bridge_version: env!("CARGO_PKG_VERSION").to_owned(),
        design_version: 5,
        rig_profile: "freshstl_mixamo_rig_v3".to_owned(),
    }
}

pub fn inspect_local_asset(path: String) -> LocalAssetInfo {
    let format = detect_asset_format(&path);
    let supported_for_import = matches!(
        format,
        AssetFormat::Fbx
            | AssetFormat::Glb
            | AssetFormat::Gltf
            | AssetFormat::Stl
    );

    LocalAssetInfo {
        path,
        format: format!("{format:?}").to_ascii_lowercase(),
        supported_for_import,
    }
}

pub fn inspect_local_scene(
    path: String,
    meters_per_unit: f32,
    skinned: bool,
) -> Result<LocalSceneInfo, String> {
    let scene = inspect_scene_file(&path, meters_per_unit, skinned)?;
    let readiness = match scene.readiness() {
        ImportReadiness::Ready => "ready",
        ImportReadiness::Unsupported => "unsupported",
    };

    Ok(LocalSceneInfo {
        path: scene.source_path,
        format: format!("{:?}", scene.format).to_ascii_lowercase(),
        byte_len: scene.byte_len,
        meters_per_unit: scene.meters_per_unit,
        skinned: scene.skinned,
        readiness: readiness.to_owned(),
    })
}

pub fn decode_local_scene(
    path: String,
    meters_per_unit: f32,
) -> Result<DecodedSceneInfo, String> {
    let format = detect_asset_format(&path);
    let scene = match format {
        AssetFormat::Glb | AssetFormat::Gltf => {
            decode_gltf_scene(&path, meters_per_unit)?
        }
        AssetFormat::Fbx => decode_fbx_scene(&path)?,
        AssetFormat::Stl => decode_stl_scene(&path, meters_per_unit)?,
        other => {
            return Err(format!(
                "Native scene decoding is not implemented for {other:?} yet"
            ))
        }
    };

    Ok(DecodedSceneInfo {
        mesh_count: scene.meshes.len() as u32,
        vertex_count: scene.vertex_count() as u64,
        index_count: scene.index_count() as u64,
        joint_count: scene.joint_count(),
        skinned_mesh_count: scene.meshes.iter().filter(|mesh| mesh.skinned).count() as u32,
    })
}

pub fn solve_ik_preview(input: BridgeIkInput) -> Option<BridgeIkResult> {
    let solved = solve_two_bone_ik(TwoBoneIkInput {
        root: input.root.into(),
        mid: input.mid.into(),
        end: input.end.into(),
        target: input.target.into(),
        pole: input.pole.into(),
    })?;

    Some(BridgeIkResult {
        mid: solved.mid.into(),
        end: solved.end.into(),
        upper_length: solved.upper_length,
        lower_length: solved.lower_length,
        clamped_distance: solved.clamped_distance,
        reached_target: solved.reached_target,
    })
}

pub async fn gpu_status() -> GpuStatus {
    match builder_render::probe_high_performance_adapter().await {
        Ok(info) => GpuStatus {
            available: true,
            name: info.name,
            backend: info.backend,
            device_type: info.device_type,
            driver: info.driver,
            driver_info: info.driver_info,
            error: String::new(),
        },
        Err(error) => GpuStatus {
            available: false,
            name: String::new(),
            backend: String::new(),
            device_type: String::new(),
            driver: String::new(),
            driver_info: String::new(),
            error,
        },
    }
}

pub async fn viewport_smoke_test(width: u32, height: u32) -> ViewportSmokeStatus {
    match ViewportRenderer::new(width, height).await {
        Ok(renderer) => {
            renderer.render_clear([0.035, 0.018, 0.075, 1.0]);
            let info = renderer.adapter_info();

            ViewportSmokeStatus {
                success: true,
                width,
                height,
                gpu_name: info.name.clone(),
                backend: info.backend.clone(),
                error: String::new(),
            }
        }
        Err(error) => ViewportSmokeStatus {
            success: false,
            width,
            height,
            gpu_name: String::new(),
            backend: String::new(),
            error,
        },
    }
}

impl NativeViewportSession {
    pub async fn create(width: u32, height: u32) -> Result<Self, String> {
        let renderer = ViewportRenderer::new(width, height).await?;
        let camera = ViewportCamera::default();

        Ok(Self {
            inner: Mutex::new(NativeViewportSessionInner {
                renderer,
                camera,
                scenes: BTreeMap::new(),
                dark_background: false,
            }),
        })
    }

    pub fn set_viewport_dark(&self, dark: bool) -> Result<(), String> {
        let mut inner = self.lock_inner()?;
        inner.dark_background = dark;
        inner.render_frame();
        Ok(())
    }

    pub fn resize(&self, width: u32, height: u32) -> Result<(), String> {
        let mut inner = self.lock_inner()?;
        inner.renderer.resize(width, height)?;
        inner.render_frame();
        Ok(())
    }

    pub fn upsert_local_scene(
        &self,
        scene_key: String,
        path: String,
        meters_per_unit: f32,
    ) -> Result<NativeSceneStatus, String> {
        let format = detect_asset_format(&path);
        let format_name = format!("{format:?}").to_ascii_lowercase();

        match format {
            AssetFormat::Glb | AssetFormat::Gltf => {
                let scene = decode_gltf_scene(&path, meters_per_unit)?;
                let status = NativeSceneStatus {
                    scene_key: scene_key.clone(),
                    path,
                    format: format_name,
                    readiness: "ready".to_owned(),
                    loaded_to_gpu: true,
                    mesh_count: scene.meshes.len() as u32,
                    vertex_count: scene.vertex_count() as u64,
                    index_count: scene.index_count() as u64,
                    joint_count: scene.joint_count(),
                    skinned_mesh_count: scene
                        .meshes
                        .iter()
                        .filter(|mesh| mesh.skinned)
                        .count() as u32,
                };

                runtime_trace("Waiting for viewport lock");
                let mut inner = self.lock_inner()?;
                runtime_trace("GPU upload entered");
                let gpu_scene = inner.renderer.upload_scene(&scene)?;
                runtime_trace("GPU upload completed; framing model");
                inner.fit_first_scene(&scene, &gpu_scene);
                inner.scenes.insert(scene_key, gpu_scene);
                runtime_trace("Submitting model frame");
                inner.render_frame();
                runtime_trace("Model frame submitted");
                Ok(status)
            }
            AssetFormat::Fbx => {
                runtime_trace("FBX decoder entered");
                let scene = decode_fbx_scene(&path)?;
                runtime_trace(&format!("FBX decoded: {} vertices, {} joints", scene.vertex_count(), scene.joint_count()));
                let status = NativeSceneStatus {
                    scene_key: scene_key.clone(),
                    path,
                    format: format_name,
                    readiness: "ready_fbx".to_owned(),
                    loaded_to_gpu: true,
                    mesh_count: scene.meshes.len() as u32,
                    vertex_count: scene.vertex_count() as u64,
                    index_count: scene.index_count() as u64,
                    joint_count: scene.joint_count(),
                    skinned_mesh_count: scene
                        .meshes
                        .iter()
                        .filter(|mesh| mesh.skinned)
                        .count() as u32,
                };

                runtime_trace("Waiting for viewport lock");
                let mut inner = self.lock_inner()?;
                runtime_trace("GPU upload entered");
                let gpu_scene = inner.renderer.upload_scene(&scene)?;
                runtime_trace("GPU upload completed; framing model");
                inner.fit_first_scene(&scene, &gpu_scene);
                inner.scenes.insert(scene_key, gpu_scene);
                runtime_trace("Submitting model frame");
                inner.render_frame();
                runtime_trace("Model frame submitted");
                Ok(status)
            },
            AssetFormat::Stl => {
                let scene = decode_stl_scene(&path, meters_per_unit)?;
                let status = NativeSceneStatus {
                    scene_key: scene_key.clone(),
                    path,
                    format: format_name,
                    readiness: "ready_stl".to_owned(),
                    loaded_to_gpu: true,
                    mesh_count: scene.meshes.len() as u32,
                    vertex_count: scene.vertex_count() as u64,
                    index_count: scene.index_count() as u64,
                    joint_count: 0,
                    skinned_mesh_count: 0,
                };

                runtime_trace("Waiting for viewport lock");
                let mut inner = self.lock_inner()?;
                runtime_trace("GPU upload entered");
                let gpu_scene = inner.renderer.upload_scene(&scene)?;
                runtime_trace("GPU upload completed; framing model");
                inner.fit_first_scene(&scene, &gpu_scene);
                inner.scenes.insert(scene_key, gpu_scene);
                runtime_trace("Submitting model frame");
                inner.render_frame();
                runtime_trace("Model frame submitted");
                Ok(status)
            },

            _ => Ok(NativeSceneStatus {
                scene_key,
                path,
                format: format_name,
                readiness: "unsupported".to_owned(),
                loaded_to_gpu: false,
                mesh_count: 0,
                vertex_count: 0,
                index_count: 0,
                joint_count: 0,
                skinned_mesh_count: 0,
            }),
        }
    }

    pub fn material_sets(&self) -> Result<Vec<BridgeMaterialSet>, String> {
        let inner = self.lock_inner()?;
        Ok(inner.scenes.iter().flat_map(|(key, scene)| {
            scene.material_sets().into_iter().map(move |(name, color, original_color)| BridgeMaterialSet {
                scene_key: key.clone(), name, color, original_color,
            })
        }).collect())
    }

    pub fn set_material_color(&self, scene_key: String, name: String, color: u32, reset: bool) -> Result<(), String> {
        let mut inner = self.lock_inner()?;
        {
            let NativeViewportSessionInner { renderer, scenes, .. } = &mut *inner;
            let scene = scenes.get_mut(&scene_key).ok_or_else(|| "Material model is no longer loaded".to_owned())?;
            renderer.set_scene_material_color(scene, &name, if reset { None } else { Some(color & 0xffffff) })?;
        }
        inner.render_frame();
        Ok(())
    }

    pub fn scene_joint_names(&self, scene_key: String) -> Result<Vec<String>, String> {
        let inner = self.lock_inner()?;
        let scene = inner
            .scenes
            .get(&scene_key)
            .ok_or_else(|| format!("Native scene {scene_key} is not loaded"))?;
        Ok(scene.joint_names().iter().filter(|name| !name.starts_with("__freshstl_bind_")).cloned().collect())
    }

    pub fn scene_joint_world_position(
        &self,
        scene_key: String,
        bone: String,
    ) -> Result<BridgeVec3, String> {
        let inner = self.lock_inner()?;
        let scene = inner
            .scenes
            .get(&scene_key)
            .ok_or_else(|| format!("Native scene {scene_key} is not loaded"))?;
        let joint_index = scene
            .joint_index(&bone)
            .ok_or_else(|| format!("Bone {bone} was not found in scene {scene_key}"))?;
        let position = scene.joint_world_position(joint_index)?;
        Ok(BridgeVec3 {
            x: position[0],
            y: position[1],
            z: position[2],
        })
    }

    pub fn world_point_screen_position(
        &self,
        point: BridgeVec3,
    ) -> Result<BridgeScreenPoint, String> {
        let inner = self.lock_inner()?;
        let (width, height) = inner.renderer.size();
        let aspect = width as f32 / height.max(1) as f32;
        let clip = project_clip(
            inner.camera.view_projection(aspect),
            [point.x, point.y, point.z],
        );
        let w = clip[3];
        if !clip.iter().all(|value| value.is_finite()) || w <= 1.0e-6 {
            return Ok(BridgeScreenPoint {
                x: 0.0,
                y: 0.0,
                depth: 1.0,
                visible: false,
            });
        }

        let ndc_x = clip[0] / w;
        let ndc_y = clip[1] / w;
        let ndc_z = clip[2] / w;
        Ok(BridgeScreenPoint {
            x: (ndc_x * 0.5 + 0.5) * width as f32,
            y: (1.0 - (ndc_y * 0.5 + 0.5)) * height as f32,
            depth: ndc_z,
            visible: ndc_x >= -1.0
                && ndc_x <= 1.0
                && ndc_y >= -1.0
                && ndc_y <= 1.0
                && ndc_z >= 0.0
                && ndc_z <= 1.0,
        })
    }

    pub fn screen_drag_world_delta_at(
        &self,
        point: BridgeVec3,
        delta_x_pixels: f32,
        delta_y_pixels: f32,
    ) -> Result<BridgeVec3, String> {
        let inner = self.lock_inner()?;
        let (_, height) = inner.renderer.size();
        let delta = inner.camera.screen_drag_world_delta(
            [point.x, point.y, point.z],
            delta_x_pixels,
            delta_y_pixels,
            height as f32,
        );
        Ok(BridgeVec3 {
            x: delta[0],
            y: delta[1],
            z: delta[2],
        })
    }

    pub fn scene_joint_screen_positions(
        &self,
        scene_key: String,
    ) -> Result<Vec<BridgeJointScreenPoint>, String> {
        self.scene_joint_screen_positions_internal(scene_key, true)
    }

    pub fn scene_joint_screen_positions_fast(
        &self,
        scene_key: String,
    ) -> Result<Vec<BridgeJointScreenPoint>, String> {
        self.scene_joint_screen_positions_internal(scene_key, false)
    }

    fn scene_joint_screen_positions_internal(
        &self,
        scene_key: String,
        depth_aware: bool,
    ) -> Result<Vec<BridgeJointScreenPoint>, String> {
        let inner = self.lock_inner()?;
        let scene = inner
            .scenes
            .get(&scene_key)
            .ok_or_else(|| format!("Native scene {scene_key} is not loaded"))?;

        let (width, height) = inner.renderer.size();
        let aspect = width as f32 / height.max(1) as f32;
        let view_projection = inner.camera.view_projection(aspect);
        let depth_buffer = if depth_aware {
            inner.renderer.read_depth32f().ok()
        } else {
            None
        };

        let globals = scene.skeleton_pose.global_matrices()?;
        let mut points = Vec::with_capacity(scene.joint_names().len());
        for (index, bone) in scene.joint_names().iter().enumerate() {
            if bone.starts_with("__freshstl_bind_") { continue; }
            let world = builder_render::transform_point(globals[index], [0.0; 3]);
            let parent = scene.skeleton_pose.parent_index(index).and_then(|p| scene.joint_names().get(p)).cloned();
            let clip = project_clip(view_projection, world);
            let w = clip[3];
            let finite = clip.iter().all(|value| value.is_finite());
            let in_front = finite && w > 1.0e-6;

            if !in_front {
                points.push(BridgeJointScreenPoint {
                    bone: bone.clone(),
                    parent: parent.clone(),
                    world: BridgeVec3 { x: world[0], y: world[1], z: world[2] },
                    x: 0.0,
                    y: 0.0,
                    depth: 1.0,
                    visible: false,
                });
                continue;
            }

            let ndc_x = clip[0] / w;
            let ndc_y = clip[1] / w;
            let ndc_z = clip[2] / w;
            let screen_x = (ndc_x * 0.5 + 0.5) * width as f32;
            let screen_y = (1.0 - (ndc_y * 0.5 + 0.5)) * height as f32;

            let in_view =
                ndc_x >= -1.05 && ndc_x <= 1.05 &&
                ndc_y >= -1.05 && ndc_y <= 1.05 &&
                ndc_z >= 0.0 && ndc_z <= 1.0;

            let depth_visible = if in_view {
                match &depth_buffer {
                    Some(depth) => joint_is_depth_visible(
                        depth,
                        width,
                        height,
                        screen_x,
                        screen_y,
                        ndc_z,
                    ),
                    None => true,
                }
            } else {
                false
            };

            points.push(BridgeJointScreenPoint {
                bone: bone.clone(),
                parent,
                world: BridgeVec3 { x: world[0], y: world[1], z: world[2] },
                x: screen_x,
                y: screen_y,
                depth: ndc_z,
                visible: in_view && depth_visible,
            });
        }

        Ok(points)
    }

    pub fn scene_joint_screen_drag_delta(
        &self,
        scene_key: String,
        bone: String,
        delta_x_pixels: f32,
        delta_y_pixels: f32,
    ) -> Result<BridgeVec3, String> {
        let inner = self.lock_inner()?;
        let scene = inner
            .scenes
            .get(&scene_key)
            .ok_or_else(|| format!("Native scene {scene_key} is not loaded"))?;
        let joint_index = scene
            .joint_index(&bone)
            .ok_or_else(|| format!("Bone {bone} was not found in scene {scene_key}"))?;
        let world = scene.joint_world_position(joint_index)?;
        let (_, height) = inner.renderer.size();
        let delta = inner.camera.screen_drag_world_delta(
            world,
            delta_x_pixels,
            delta_y_pixels,
            height as f32,
        );
        Ok(BridgeVec3 {
            x: delta[0],
            y: delta[1],
            z: delta[2],
        })
    }

    fn baked_merged_scene(&self) -> Result<(RenderScene, u32), String> {
        let inner = self.lock_inner()?;
        if inner.scenes.is_empty() {
            return Err("Builder viewport has no loaded scenes".to_owned());
        }

        let mut merged = RenderScene::default();
        let scene_count = inner.scenes.len() as u32;
        for (scene_key, scene) in &inner.scenes {
            let mut baked = scene.baked_current_scene()?;
            for mesh in &mut baked.meshes {
                mesh.name = format!("{scene_key}:{}", mesh.name);
            }
            merged.meshes.extend(baked.meshes);
        }
        if merged.is_empty() {
            return Err("Current Builder viewport has no exportable geometry".to_owned());
        }
        Ok((merged, scene_count))
    }

    pub fn preview_safe_repair(&self) -> Result<BridgeSafeRepairReport, String> {
        let (merged, _) = self.baked_merged_scene()?;
        let (repaired, repair) = safe_repair_scene(&merged);
        let validation = validate_print_scene(&repaired);

        Ok(BridgeSafeRepairReport {
            removed_invalid_triangles: repair
                .removed_invalid_triangles
                .min(u32::MAX as u64) as u32,
            removed_degenerate_triangles: repair
                .removed_degenerate_triangles
                .min(u32::MAX as u64) as u32,
            kept_triangles: repair.kept_triangles.min(u32::MAX as u64) as u32,
            remaining_boundary_edges: validation
                .boundary_edges
                .min(u32::MAX as u64) as u32,
            remaining_non_manifold_edges: validation
                .non_manifold_edges
                .min(u32::MAX as u64) as u32,
            remaining_winding_edges: validation
                .inconsistent_winding_edges
                .min(u32::MAX as u64) as u32,
            remaining_shells: validation.connected_components,
            watertight: validation.watertight(),
        })
    }

    pub fn export_repaired_stl(
        &self,
        path: String,
    ) -> Result<BridgeExportStatus, String> {
        if path.trim().is_empty() {
            return Err("Export path must not be empty".to_owned());
        }
        let (merged, scene_count) = self.baked_merged_scene()?;
        let (mut repaired, _) = safe_repair_scene(&merged);
        if repaired.is_empty() {
            return Err("Safe repair removed all printable geometry".to_owned());
        }
        let validation = validate_print_scene(&repaired);
        if validation.invalid_indices > 0 {
            return Err("Safe repair could not resolve invalid indices".to_owned());
        }

        let triangle_count = repaired
            .meshes
            .iter()
            .map(|mesh| (mesh.indices.len() / 3) as u64)
            .sum::<u64>()
            .min(u32::MAX as u64) as u32;
        let mesh_count = repaired.meshes.len() as u32;

        prepare_print_scene(&mut repaired)?;
        write_binary_stl(&repaired, &path)?;
        Ok(BridgeExportStatus {
            path,
            scene_count,
            mesh_count,
            triangle_count,
        })
    }

    pub fn export_repaired_three_mf(
        &self,
        path: String,
    ) -> Result<BridgeExportStatus, String> {
        if path.trim().is_empty() {
            return Err("Export path must not be empty".to_owned());
        }
        let (merged, scene_count) = self.baked_merged_scene()?;
        let (mut repaired, _) = safe_repair_scene(&merged);
        if repaired.is_empty() {
            return Err("Safe repair removed all printable geometry".to_owned());
        }
        let validation = validate_print_scene(&repaired);
        if validation.invalid_indices > 0 {
            return Err("Safe repair could not resolve invalid indices".to_owned());
        }

        let triangle_count = repaired
            .meshes
            .iter()
            .map(|mesh| (mesh.indices.len() / 3) as u64)
            .sum::<u64>()
            .min(u32::MAX as u64) as u32;
        let mesh_count = repaired.meshes.len() as u32;

        prepare_print_scene(&mut repaired)?;
        write_3mf(&repaired, &path)?;
        Ok(BridgeExportStatus {
            path,
            scene_count,
            mesh_count,
            triangle_count,
        })
    }

    pub fn validate_current_print(&self) -> Result<BridgePrintValidation, String> {
        let (merged, _) = self.baked_merged_scene()?;
        let report = validate_print_scene(&merged);
        Ok(BridgePrintValidation {
            mesh_count: report.mesh_count,
            triangle_count: report.triangle_count.min(u32::MAX as u64) as u32,
            degenerate_triangles: report.degenerate_triangles.min(u32::MAX as u64) as u32,
            boundary_edges: report.boundary_edges.min(u32::MAX as u64) as u32,
            non_manifold_edges: report.non_manifold_edges.min(u32::MAX as u64) as u32,
            invalid_indices: report.invalid_indices.min(u32::MAX as u64) as u32,
            inconsistent_winding_edges: report.inconsistent_winding_edges.min(u32::MAX as u64) as u32,
            connected_components: report.connected_components,
            size_x_millimeters: report.size_meters[0] * 1000.0,
            size_y_millimeters: report.size_meters[1] * 1000.0,
            size_z_millimeters: report.size_meters[2] * 1000.0,
            watertight: report.watertight(),
        })
    }

    pub fn export_current_stl(
        &self,
        path: String,
    ) -> Result<BridgeExportStatus, String> {
        if path.trim().is_empty() {
            return Err("Export path must not be empty".to_owned());
        }
        let (mut merged, scene_count) = self.baked_merged_scene()?;
        let triangle_count = merged
            .meshes
            .iter()
            .map(|mesh| (mesh.indices.len() / 3) as u64)
            .sum::<u64>()
            .min(u32::MAX as u64) as u32;
        let mesh_count = merged.meshes.len() as u32;
        prepare_print_scene(&mut merged)?;
        write_binary_stl(&merged, &path)?;
        Ok(BridgeExportStatus {
            path,
            scene_count,
            mesh_count,
            triangle_count,
        })
    }

    pub fn export_current_three_mf(
        &self,
        path: String,
    ) -> Result<BridgeExportStatus, String> {
        if path.trim().is_empty() {
            return Err("Export path must not be empty".to_owned());
        }
        let (mut merged, scene_count) = self.baked_merged_scene()?;
        let triangle_count = merged
            .meshes
            .iter()
            .map(|mesh| (mesh.indices.len() / 3) as u64)
            .sum::<u64>()
            .min(u32::MAX as u64) as u32;
        let mesh_count = merged.meshes.len() as u32;
        prepare_print_scene(&mut merged)?;
        write_3mf(&merged, &path)?;
        Ok(BridgeExportStatus {
            path,
            scene_count,
            mesh_count,
            triangle_count,
        })
    }

    pub fn remove_scene(&self, scene_key: String) -> Result<bool, String> {
        let mut inner = self.lock_inner()?;
        let removed = inner.scenes.remove(&scene_key).is_some();
        if removed {
            inner.render_frame();
        }
        Ok(removed)
    }

    pub fn clear_scenes(&self) -> Result<(), String> {
        let mut inner = self.lock_inner()?;
        inner.scenes.clear();
        inner.render_frame();
        Ok(())
    }

    pub fn loaded_scene_count(&self) -> Result<u32, String> {
        let inner = self.lock_inner()?;
        Ok(inner.scenes.len() as u32)
    }

    pub fn set_scene_model_transform(
        &self,
        scene_key: String,
        transform: BridgeSceneTransform,
    ) -> Result<(), String> {
        if !transform.scale.is_finite() || transform.scale <= 0.0 {
            return Err("Scene scale must be finite and positive".to_owned());
        }

        let mut inner = self.lock_inner()?;
        {
            let NativeViewportSessionInner {
                renderer,
                scenes,
                ..
            } = &mut *inner;
            let scene = scenes
                .get_mut(&scene_key)
                .ok_or_else(|| format!("Native scene {scene_key} is not loaded"))?;

            renderer.set_scene_model_transform(
                scene,
                [
                    transform.translation.x,
                    transform.translation.y,
                    transform.translation.z,
                ],
                [
                    transform.rotation.x,
                    transform.rotation.y,
                    transform.rotation.z,
                ],
                transform.scale,
            )?;
        }
        inner.render_frame();
        Ok(())
    }

    pub fn apply_scene_web_preset(&self, scene_key: String, rotations: Vec<super::rig::BridgeFkRotation>) -> Result<u32,String> {
        let mut inner = self.lock_inner()?;
        let rotations: Vec<_> = rotations.into_iter().map(|r| (r.bone,[r.rotation.x,r.rotation.y,r.rotation.z])).collect();
        let matched = {
            let NativeViewportSessionInner { renderer, scenes, .. } = &mut *inner;
            let scene = scenes.get_mut(&scene_key).ok_or_else(|| "Base character is not loaded".to_owned())?;
            if !rotations.is_empty() && !rotations.iter().any(|(name,_)| scene.joint_index(name).is_some()) {
                return Err("Preset does not match the character rig".into());
            }
            let matched = renderer.apply_scene_web_preset(scene,&rotations)?;
            for (key, accessory) in scenes.iter_mut() {
                if *key != scene_key && accessory.joint_count > 0 {
                    renderer.apply_scene_web_preset(accessory,&rotations)?;
                }
            }
            matched
        };
        inner.render_frame();
        Ok(matched as u32)
    }

    pub fn set_scene_fk_rotation(
        &self,
        scene_key: String,
        bone: String,
        x: f32,
        y: f32,
        z: f32,
    ) -> Result<(), String> {
        if bone.trim().is_empty() {
            return Err("FK rotation requires a non-empty bone name".to_owned());
        }
        if !x.is_finite() || !y.is_finite() || !z.is_finite() {
            return Err("FK rotation requires finite Euler values".to_owned());
        }

        let mut inner = self.lock_inner()?;
        {
            let NativeViewportSessionInner {
                renderer,
                scenes,
                ..
            } = &mut *inner;
            let scene = scenes
                .get_mut(&scene_key)
                .ok_or_else(|| format!("Native scene {scene_key} is not loaded"))?;
            let joint_index = scene
                .joint_index(&bone)
                .ok_or_else(|| format!("Bone {bone} was not found in scene {scene_key}"))?;
            renderer.set_scene_joint_euler_xyz(scene, joint_index, x, y, z)?;
        }
        inner.render_frame();
        Ok(())
    }

    pub fn set_scene_two_bone_ik(
        &self,
        scene_key: String,
        upper: String,
        lower: String,
        end: String,
        target: BridgeVec3,
        pole: BridgeVec3,
    ) -> Result<BridgeIkResult, String> {
        if upper.trim().is_empty() || lower.trim().is_empty() || end.trim().is_empty() {
            return Err("IK chain requires upper, lower and end joint names".to_owned());
        }

        let mut inner = self.lock_inner()?;
        let result = {
            let NativeViewportSessionInner {
                renderer,
                scenes,
                ..
            } = &mut *inner;
            let scene = scenes
                .get_mut(&scene_key)
                .ok_or_else(|| format!("Native scene {scene_key} is not loaded"))?;

            let upper_index = scene
                .joint_index(&upper)
                .ok_or_else(|| format!("Upper IK joint {upper} was not found in scene {scene_key}"))?;
            let lower_index = scene
                .joint_index(&lower)
                .ok_or_else(|| format!("Lower IK joint {lower} was not found in scene {scene_key}"))?;
            let end_index = scene
                .joint_index(&end)
                .ok_or_else(|| format!("End IK joint {end} was not found in scene {scene_key}"))?;

            let root_position = scene.joint_world_position(upper_index)?;
            let mid_position = scene.joint_world_position(lower_index)?;
            let end_position = scene.joint_world_position(end_index)?;

            let solved = solve_two_bone_ik(TwoBoneIkInput {
                root: Vec3::new(root_position[0], root_position[1], root_position[2]),
                mid: Vec3::new(mid_position[0], mid_position[1], mid_position[2]),
                end: Vec3::new(end_position[0], end_position[1], end_position[2]),
                target: target.into(),
                pole: pole.into(),
            })
            .ok_or_else(|| "IK chain is collapsed or cannot be solved".to_owned())?;

            renderer.apply_scene_two_bone_solution(
                scene,
                upper_index,
                lower_index,
                end_index,
                [solved.mid.x, solved.mid.y, solved.mid.z],
                [solved.end.x, solved.end.y, solved.end.z],
            )?;

            BridgeIkResult {
                mid: solved.mid.into(),
                end: solved.end.into(),
                upper_length: solved.upper_length,
                lower_length: solved.lower_length,
                clamped_distance: solved.clamped_distance,
                reached_target: solved.reached_target,
            }
        };

        inner.render_frame();
        Ok(result)
    }

    pub fn set_scene_hand_open(
        &self,
        scene_key: String,
        open_amount: f32,
    ) -> Result<u32, String> {
        if !open_amount.is_finite() {
            return Err("Hand open amount must be finite".to_owned());
        }

        let mut inner = self.lock_inner()?;
        let affected = {
            let NativeViewportSessionInner {
                renderer,
                scenes,
                ..
            } = &mut *inner;
            let scene = scenes
                .get_mut(&scene_key)
                .ok_or_else(|| format!("Native scene {scene_key} is not loaded"))?;
            renderer.set_scene_hand_open(scene, open_amount)? as u32
        };

        inner.render_frame();
        Ok(affected)
    }

    pub fn reset_scene_pose(&self, scene_key: String) -> Result<(), String> {
        let mut inner = self.lock_inner()?;
        {
            let NativeViewportSessionInner {
                renderer,
                scenes,
                ..
            } = &mut *inner;
            let scene = scenes
                .get_mut(&scene_key)
                .ok_or_else(|| format!("Native scene {scene_key} is not loaded"))?;
            renderer.reset_scene_pose(scene)?;
        }
        inner.render_frame();
        Ok(())
    }

    pub fn render_frame(&self) -> Result<(), String> {
        let inner = self.lock_inner()?;
        inner.render_frame();
        Ok(())
    }

    /// Transfers the actual GPU-rendered image through the same Rust library
    /// used by the Flutter bridge, independently of native texture registration.
    pub fn read_viewport_frame(&self) -> Result<BridgeViewportFrame, String> {
        let inner = self.lock_inner()?;
        // Always read the current scene and camera, not a previously cleared target.
        inner.render_frame();
        let (width, height) = inner.renderer.size();
        let rgba = inner.renderer.read_rgba8()?;
        Ok(BridgeViewportFrame { width, height, rgba })
    }

    /// The transform call has already rendered; copy that frame without
    /// submitting the same draw a second time for each pointer update.
    pub fn read_rendered_viewport_frame(&self) -> Result<BridgeViewportFrame, String> {
        let inner = self.lock_inner()?;
        let (width, height) = inner.renderer.size();
        let rgba = inner.renderer.read_rgba8()?;
        Ok(BridgeViewportFrame { width, height, rgba })
    }

    pub fn publish_frame(&self) -> Result<(), String> {
        let inner = self.lock_inner()?;
        inner.publish_frame()
    }

    pub fn render_clear(&self, color: BridgeColor) -> Result<(), String> {
        let inner = self.lock_inner()?;
        inner
            .renderer
            .render_clear([color.r, color.g, color.b, color.a]);
        Ok(())
    }

    pub fn orbit(
        &self,
        delta_x: f32,
        delta_y: f32,
        sensitivity: f32,
    ) -> Result<BridgeCameraState, String> {
        let mut inner = self.lock_inner()?;
        inner.camera.orbit(delta_x, delta_y, sensitivity);
        inner.render_frame();
        Ok(inner.camera.into())
    }

    pub fn zoom(&self, delta: f32, sensitivity: f32) -> Result<BridgeCameraState, String> {
        let mut inner = self.lock_inner()?;
        inner.camera.zoom(delta, sensitivity);
        inner.render_frame();
        Ok(inner.camera.into())
    }

    pub fn set_view_preset(
        &self,
        preset: BridgeViewPreset,
    ) -> Result<BridgeCameraState, String> {
        let mut inner = self.lock_inner()?;
        inner.camera.set_preset(preset.into());
        inner.render_frame();
        Ok(inner.camera.into())
    }

    pub fn pan_camera(&self, delta_x: f32, delta_y: f32) -> Result<BridgeCameraState, String> {
        let mut inner = self.lock_inner()?;
        let (_, height) = inner.renderer.size();
        let d = inner.camera.screen_drag_world_delta(inner.camera.target, delta_x, delta_y, height as f32);
        for axis in 0..3 { inner.camera.target[axis] -= d[axis]; }
        inner.render_frame();
        Ok(inner.camera.into())
    }

    pub fn frame_all_models(&self) -> Result<BridgeCameraState, String> {
        let mut inner = self.lock_inner()?;
        let mut merged = RenderScene::default();
        for scene in inner.scenes.values() {
            merged.meshes.extend(scene.baked_current_scene()?.meshes);
        }
        if !merged.is_empty() {
            let (w, h) = inner.renderer.size();
            fit_camera_to_geometry(&mut inner.camera, &merged, w as f32 / h.max(1) as f32);
        }
        inner.render_frame();
        Ok(inner.camera.into())
    }

    pub fn camera_state(&self) -> Result<BridgeCameraState, String> {
        let inner = self.lock_inner()?;
        Ok(inner.camera.into())
    }

    pub fn viewport_size(&self) -> Result<BridgeViewportSize, String> {
        let inner = self.lock_inner()?;
        let (width, height) = inner.renderer.size();
        Ok(BridgeViewportSize { width, height })
    }

    pub fn gpu_status(&self) -> Result<GpuStatus, String> {
        let inner = self.lock_inner()?;
        let info = inner.renderer.adapter_info();

        Ok(GpuStatus {
            available: true,
            name: info.name.clone(),
            backend: info.backend.clone(),
            device_type: info.device_type.clone(),
            driver: info.driver.clone(),
            driver_info: info.driver_info.clone(),
            error: String::new(),
        })
    }

    fn lock_inner(&self) -> Result<std::sync::MutexGuard<'_, NativeViewportSessionInner>, String> {
        self.inner
            .lock()
            .map_err(|_| "Native viewport session lock was poisoned".to_owned())
    }
}



fn fit_camera_to_geometry(camera: &mut ViewportCamera, scene: &RenderScene, aspect: f32) {
    let mut low = [f32::INFINITY; 3];
    let mut high = [f32::NEG_INFINITY; 3];
    for vertex in scene.meshes.iter().flat_map(|mesh| mesh.vertices.iter()) {
        if !vertex.position.iter().all(|v| v.is_finite()) { continue; }
        for axis in 0..3 {
            low[axis] = low[axis].min(vertex.position[axis]);
            high[axis] = high[axis].max(vertex.position[axis]);
        }
    }
    if !low.iter().all(|v| v.is_finite()) { return; }
    let center = std::array::from_fn(|axis| low[axis] * 0.5 + high[axis] * 0.5);
    let half: [f32; 3] = std::array::from_fn(|axis| (high[axis] - low[axis]) * 0.5);
    let radius = half.iter().map(|v| v * v).sum::<f32>().sqrt();
    if !radius.is_finite() { return; }
    let vertical = (45.0_f32.to_radians() * 0.5).tan();
    let horizontal = vertical * aspect.max(0.01);
    let angle = vertical.min(horizontal).atan();
    camera.target = center;
    camera.distance = (radius.max(0.001) / angle.sin() * 1.18).clamp(0.05, 500.0);
}

#[cfg(test)]
#[test]
fn fit_camera_centers_small_offset_model() {
    let mut camera = ViewportCamera::default();
    let mut scene = RenderScene::default();
    scene.meshes.push(builder_render::RenderMesh {
        vertices: vec![
            builder_render::RenderVertex { position: [1.0, 2.0, 3.0], ..Default::default() },
            builder_render::RenderVertex { position: [1.1, 2.2, 3.1], ..Default::default() },
        ],
        ..Default::default()
    });
    fit_camera_to_geometry(&mut camera, &scene, 1.0);
    assert!((camera.target[1] - 2.1).abs() < 0.0001);
    assert!(camera.distance > 0.1 && camera.distance < 1.0);
}

// Builder world is right-handed Y-up; print files use Z-up. Center all
// equipped parts together and ground the lowest vertex without changing size.
fn prepare_print_scene(scene: &mut RenderScene) -> Result<(), String> {
    let mut min = [f32::INFINITY; 3];
    let mut max = [f32::NEG_INFINITY; 3];
    for mesh in &scene.meshes {
        for vertex in &mesh.vertices {
            for axis in 0..3 {
                let v = vertex.position[axis];
                if !v.is_finite() { return Err("Print geometry has non-finite coordinates".into()); }
                min[axis] = min[axis].min(v);
                max[axis] = max[axis].max(v);
            }
        }
    }
    if !min[1].is_finite() { return Err("Print scene has no vertices".into()); }
    let cx = min[0] * 0.5 + max[0] * 0.5;
    let cz = min[2] * 0.5 + max[2] * 0.5;
    for mesh in &mut scene.meshes {
        for vertex in &mut mesh.vertices {
            let [x,y,z] = vertex.position;
            vertex.position = [x-cx, -(z-cz), y-min[1]];
            let [nx,ny,nz] = vertex.normal;
            vertex.normal = [nx,-nz,ny];
        }
    }
    Ok(())
}

fn joint_is_depth_visible(
    depth: &[f32],
    width: u32,
    height: u32,
    screen_x: f32,
    screen_y: f32,
    joint_depth: f32,
) -> bool {
    if depth.len() != width as usize * height as usize {
        return true;
    }
    if !screen_x.is_finite() || !screen_y.is_finite() || !joint_depth.is_finite() {
        return false;
    }

    let x = screen_x.floor().clamp(0.0, width.saturating_sub(1) as f32) as u32;
    let y = screen_y.floor().clamp(0.0, height.saturating_sub(1) as f32) as u32;
    let radius = 2_i32;
    let mut nearest = 1.0_f32;

    for oy in -radius..=radius {
        for ox in -radius..=radius {
            let sx = (x as i32 + ox).clamp(0, width.saturating_sub(1) as i32) as u32;
            let sy = (y as i32 + oy).clamp(0, height.saturating_sub(1) as i32) as u32;
            let value = depth[(sy * width + sx) as usize];
            if value.is_finite() {
                nearest = nearest.min(value);
            }
        }
    }

    const DEPTH_TOLERANCE: f32 = 0.008;
    joint_depth <= nearest + DEPTH_TOLERANCE
}

fn project_clip(matrix: [[f32; 4]; 4], point: [f32; 3]) -> [f32; 4] {
    let vector = [point[0], point[1], point[2], 1.0];
    [
        matrix[0][0] * vector[0]
            + matrix[1][0] * vector[1]
            + matrix[2][0] * vector[2]
            + matrix[3][0] * vector[3],
        matrix[0][1] * vector[0]
            + matrix[1][1] * vector[1]
            + matrix[2][1] * vector[2]
            + matrix[3][1] * vector[3],
        matrix[0][2] * vector[0]
            + matrix[1][2] * vector[1]
            + matrix[2][2] * vector[2]
            + matrix[3][2] * vector[3],
        matrix[0][3] * vector[0]
            + matrix[1][3] * vector[1]
            + matrix[2][3] * vector[2]
            + matrix[3][3] * vector[3],
    ]
}

impl From<ViewportCamera> for BridgeCameraState {
    fn from(value: ViewportCamera) -> Self {
        Self {
            yaw: value.yaw,
            pitch: value.pitch,
            distance: value.distance,
            target_x: value.target[0],
            target_y: value.target[1],
            target_z: value.target[2],
        }
    }
}

impl From<BridgeViewPreset> for ViewPreset {
    fn from(value: BridgeViewPreset) -> Self {
        match value {
            BridgeViewPreset::Front => ViewPreset::Front,
            BridgeViewPreset::Back => ViewPreset::Back,
            BridgeViewPreset::Left => ViewPreset::Left,
            BridgeViewPreset::Right => ViewPreset::Right,
            BridgeViewPreset::Top => ViewPreset::Top,
            BridgeViewPreset::Bottom => ViewPreset::Bottom,
        }
    }
}

impl From<BridgeVec3> for Vec3 {
    fn from(value: BridgeVec3) -> Self {
        Vec3::new(value.x, value.y, value.z)
    }
}

impl From<Vec3> for BridgeVec3 {
    fn from(value: Vec3) -> Self {
        Self {
            x: value.x,
            y: value.y,
            z: value.z,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn print_export_keeps_size_and_grounds_z_up() {
        let mut scene=RenderScene::default();
        scene.meshes.push(builder_render::RenderMesh {
            vertices:vec![
                builder_render::RenderVertex{position:[2.0,3.0,4.0],..Default::default()},
                builder_render::RenderVertex{position:[2.2,3.5,4.4],..Default::default()},
            ], ..Default::default()
        });
        prepare_print_scene(&mut scene).unwrap();
        let a=scene.meshes[0].vertices[0].position;
        let b=scene.meshes[0].vertices[1].position;
        assert!(a[2].abs()<1e-6);
        assert!((b[2]-0.5).abs()<1e-6);
        assert!((a[0]+b[0]).abs()<1e-6);
        assert!((a[1]+b[1]).abs()<1e-6);
        assert!((b[0]-a[0]-0.2).abs()<1e-6);
    }

    #[test]
    fn bridge_ik_uses_builder_core_solver() {
        let solved = solve_ik_preview(BridgeIkInput {
            root: BridgeVec3 { x: 0.0, y: 0.0, z: 0.0 },
            mid: BridgeVec3 { x: 0.0, y: 1.0, z: 0.0 },
            end: BridgeVec3 { x: 0.0, y: 2.0, z: 0.0 },
            target: BridgeVec3 { x: 1.0, y: 1.0, z: 0.0 },
            pole: BridgeVec3 { x: 0.0, y: 0.0, z: 1.0 },
        })
        .expect("valid chain");

        assert!(solved.reached_target);
        assert!((solved.end.x - 1.0).abs() < 1.0e-4);
        assert!((solved.end.y - 1.0).abs() < 1.0e-4);
    }

    #[test]
    fn joint_depth_visibility_rejects_occluded_points() {
        let depth = vec![0.4_f32; 25];
        assert!(joint_is_depth_visible(&depth, 5, 5, 2.0, 2.0, 0.405));
        assert!(!joint_is_depth_visible(&depth, 5, 5, 2.0, 2.0, 0.7));
    }

    #[test]
    fn clip_projection_preserves_homogeneous_w() {
        let identity = [
            [1.0, 0.0, 0.0, 0.0],
            [0.0, 1.0, 0.0, 0.0],
            [0.0, 0.0, 1.0, 0.0],
            [0.0, 0.0, 0.0, 1.0],
        ];
        assert_eq!(
            project_clip(identity, [0.25, -0.5, 0.75]),
            [0.25, -0.5, 0.75, 1.0]
        );
    }

    #[test]
    fn bridge_reports_contract_versions() {
        let status = core_status();
        assert_eq!(status.design_version, 5);
        assert_eq!(status.rig_profile, "freshstl_mixamo_rig_v3");
    }
}
