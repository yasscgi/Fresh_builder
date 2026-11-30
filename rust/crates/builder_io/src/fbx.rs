use std::{
    collections::{HashMap, HashSet},
    path::Path,
};

use builder_render::{
    identity_matrix, RenderJoint, RenderMaterial, RenderMesh, RenderScene, RenderSkeleton,
    RenderVertex,
};

pub fn decode_fbx_scene(path: impl AsRef<Path>) -> Result<RenderScene, String> {
    let path = path.as_ref();
    let path_str = path
        .to_str()
        .ok_or_else(|| format!("FBX path is not valid UTF-8: {}", path.display()))?;

    let opts = ufbx::LoadOpts {
        target_axes: ufbx::CoordinateAxes::right_handed_y_up(),
        target_unit_meters: 1.0,
        target_camera_axes: ufbx::CoordinateAxes::right_handed_y_up(),
        target_light_axes: ufbx::CoordinateAxes::right_handed_y_up(),
        space_conversion: ufbx::SpaceConversion::ModifyGeometry,
        generate_missing_normals: true,
        normalize_normals: true,
        ignore_animation: true,
        clean_skin_weights: true,
        skip_skin_vertices: false,
        load_external_files: false,
        ignore_missing_external_files: true,
        ..Default::default()
    };

    let started = std::time::Instant::now();
    let scene = ufbx::load_file(path_str, opts).map_err(|error| {
        format!(
            "Failed to decode FBX {}: {}",
            path.display(),
            error.description
        )
    })?;

    // Builder FBX files are individual assets. Some exporters preserve hidden
    // authoring flags on every object, even though the geometry is intentional.
    // Prefer visible polygon meshes, but if none exist, include hidden meshes.
    let mut polygon_nodes = 0usize;
    let mut visible_polygon_nodes = 0usize;
    let mut source_faces = 0usize;
    for node in &scene.nodes {
        if node.is_root { continue; }
        let Some(mesh) = &node.mesh else { continue; };
        source_faces += mesh.faces.len();
        if mesh.num_triangles == 0 || mesh.faces.is_empty() { continue; }
        polygon_nodes += 1;
        if node.visible { visible_polygon_nodes += 1; }
    }
    let include_hidden = visible_polygon_nodes == 0 && polygon_nodes > 0;
    if include_hidden {
        eprintln!("FreshBuilder FBX: all {polygon_nodes} polygon mesh nodes are hidden; importing the asset geometry");
    }
    // Both skeleton collection and geometry decoding must use the same policy.
    let (skeleton, bone_joint_indices) = build_skeleton(&scene, include_hidden)?;

    let mut rendered = RenderScene {
        meshes: Vec::new(),
        skeleton,
    };

    for node in &scene.nodes {
        if node.is_root || (!node.visible && !include_hidden) {
            continue;
        }

        let Some(mesh_ref) = &node.mesh else {
            continue;
        };
        let mesh = &**mesh_ref;
        if mesh.num_triangles == 0 || mesh.faces.is_empty() {
            continue;
        }

        let skin = if mesh.skin_deformers.is_empty() {
            None
        } else {
            Some(&mesh.skin_deformers[0])
        };

        // Resolve each unique control vertex only once. Triangle corners reuse
        // the same skin weights; walking the skin list per corner is expensive.
        let cached_weights = if let Some(skin) = skin {
            let mut cluster_joints = Vec::with_capacity(skin.clusters.len());
            for cluster in &skin.clusters {
                let bone = cluster.bone_node.as_deref()
                    .ok_or_else(|| "FBX skin cluster is missing its bone node".to_owned())?;
                let joint = *bone_joint_indices.get(&bone.element.typed_id)
                    .ok_or_else(|| "FBX cluster bone is missing from the shared rig".to_owned())?;
                cluster_joints.push(binding_joint(
                    &mut rendered.skeleton, joint, matrix_to_render(cluster.geometry_to_bone),
                )?);
            }
            let mut values = Vec::with_capacity(skin.vertices.len());
            for index in 0..skin.vertices.len() {
                values.push(skin_weights(skin, index, &cluster_joints)?);
            }
            Some(values)
        } else { None };
        let mut material_meshes = std::collections::BTreeMap::<usize, RenderMesh>::new();
        let mut tri_indices =
            vec![0_u32; (mesh.max_face_triangles * 3).max(3)];
        let normal_matrix = ufbx::matrix_for_normals(&node.geometry_to_world);

        for (face_index, &face) in mesh.faces.iter().enumerate() {
            let slot = mesh.face_material.get(face_index).copied().unwrap_or(0) as usize;
            let part = material_meshes.entry(slot).or_insert_with(|| {
                let material = node.materials.get(slot).or_else(|| mesh.materials.get(slot));
                let surface = material.map(|m| fbx_material(m)).unwrap_or_else(|| RenderMaterial {
                    name: if slot == 0 { node.element.name.to_string() } else { format!("Material {}", slot + 1) },
                    ..Default::default()
                });
                RenderMesh {
                    name: format!("{}:{}", node.element.name, slot),
                    material: surface, skinned: skin.is_some(), ..Default::default()
                }
            });
            let triangle_count = mesh.triangulate_face(&mut tri_indices, face);
            let corner_count = triangle_count as usize * 3;

            for &source_index in &tri_indices[..corner_count] {
                let source_index = source_index as usize;
                let local_position = mesh.vertex_position[source_index];
                let local_normal = mesh.vertex_normal[source_index];

                let (position, normal, joints, weights) =
                    if let Some(cached) = &cached_weights {
                        let control_vertex = mesh.vertex_indices[source_index] as usize;
                        let (joints, weights) = *cached.get(control_vertex)
                            .ok_or_else(|| format!("FBX skin vertex {control_vertex} is missing"))?;

                        if weights.iter().sum::<f32>() > f32::EPSILON {
                            (vec3_to_f32(local_position), normalize_vec3(local_normal), joints, weights)
                        } else {
                            // Unweighted vertices must still be in world space.
                            (vec3_to_f32(ufbx::transform_position(&node.geometry_to_world, local_position)),
                             normalize_vec3(ufbx::transform_direction(&normal_matrix, local_normal)), joints, weights)
                        }
                    } else {
                        let world_position = ufbx::transform_position(
                            &node.geometry_to_world,
                            local_position,
                        );
                        let world_normal = ufbx::vec3_normalize(
                            ufbx::transform_direction(
                                &normal_matrix,
                                local_normal,
                            ),
                        );
                        (
                            vec3_to_f32(world_position),
                            vec3_to_f32(world_normal),
                            [0; 4],
                            [0.0; 4],
                        )
                    };

                let uv = if mesh.vertex_uv.exists {
                    let value = mesh.vertex_uv[source_index];
                    [value.x as f32, value.y as f32]
                } else {
                    [0.0, 0.0]
                };

                let vertex_index = part.vertices.len() as u32;
                part.vertices.push(RenderVertex {
                    position,
                    normal,
                    uv,
                    joints,
                    weights,
                });
                part.indices.push(vertex_index);
            }
        }

        rendered.meshes.extend(material_meshes.into_values().filter(|part| !part.indices.is_empty()));
    }

    if rendered.is_empty() {
        return Err(format!(
            "FBX {} contains no renderable mesh geometry ({} nodes, {} mesh objects with polygon triangles, {} visible polygon objects, {} source faces, hidden fallback: {})",
            path.display(), scene.nodes.len(), polygon_nodes, visible_polygon_nodes, source_faces, include_hidden
        ));
    }

    eprintln!("FreshBuilder FBX decoded {} vertices in {:?}", rendered.vertex_count(), started.elapsed());
    Ok(rendered)
}

fn fbx_material(material: &ufbx::Material) -> RenderMaterial {
    let map = if material.pbr.base_color.has_value {
        &material.pbr.base_color
    } else { &material.fbx.diffuse_color };
    let v = &map.value_vec4;
    let color = if map.has_value {
        [v.x as f32, v.y as f32, v.z as f32, 1.0].map(|v| if v.is_finite() { v.clamp(0.0, 1.0) } else { 0.65 })
    } else { RenderMaterial::default().color };
    let name = material.element.name.to_string();
    RenderMaterial { name: if name.is_empty() { "Default".into() } else { name }, color }
}

fn build_skeleton(
    scene: &ufbx::Scene,
    include_hidden: bool,
) -> Result<(RenderSkeleton, HashMap<u32, u16>), String> {
    let mut included = HashSet::<u32>::new();
    let mut inverse_by_node = HashMap::<u32, ufbx::Matrix>::new();

    for node in &scene.nodes {
        if node.is_root || (!node.visible && !include_hidden) { continue; }
        let Some(mesh) = &node.mesh else { continue; };
        if mesh.num_triangles == 0 || mesh.faces.is_empty() { continue; }
        if mesh.skin_deformers.len() > 1 {
            return Err(format!("FBX node '{}' has multiple skin deformers on one mesh; only one per mesh is supported.", node.element.name));
        }
        if mesh.skin_deformers.is_empty() { continue; }
        let skin = &mesh.skin_deformers[0];
        for cluster in &skin.clusters {
            let bone = cluster.bone_node.as_deref()
                .ok_or_else(|| "FBX skin cluster is missing its bone node".to_owned())?;
            inverse_by_node.entry(bone.element.typed_id).or_insert(cluster.geometry_to_bone);
            let mut current = Some(bone);
            while let Some(node) = current {
                included.insert(node.element.typed_id);
                current = node.parent.as_deref();
            }
        }
    }

    let mut nodes: Vec<&ufbx::Node> = scene
        .nodes
        .iter()
        .map(|node| &**node)
        .filter(|node| included.contains(&node.element.typed_id))
        .collect();
    nodes.sort_by_key(|node| node.node_depth);

    if nodes.len() > u16::MAX as usize {
        return Err("FBX skeleton exceeds 65535 joints".to_owned());
    }

    let index_by_node: HashMap<u32, u16> = nodes
        .iter()
        .enumerate()
        .map(|(index, node)| (node.element.typed_id, index as u16))
        .collect();

    let joints = nodes
        .iter()
        .map(|node| {
            let parent = node
                .parent
                .as_deref()
                .and_then(|parent| index_by_node.get(&parent.element.typed_id))
                .copied()
                .map(u32::from);

            let local_matrix = if node.parent.is_none() {
                matrix_to_render(node.node_to_world)
            } else {
                matrix_to_render(node.node_to_parent)
            };

            let inverse_bind_matrix = inverse_by_node
                .get(&node.element.typed_id)
                .copied()
                .map(matrix_to_render)
                .unwrap_or_else(identity_matrix);

            RenderJoint {
                name: node.element.name.to_string(),
                parent,
                inverse_bind_matrix,
                local_matrix,
            }
        })
        .collect();

    Ok((RenderSkeleton { joints }, index_by_node))
}

// The same bone can have different inverse binds for separate FBX meshes.
// A hidden identity child inherits the real bone's animation while retaining
// the exact cluster-specific inverse bind. No duplicated editable rig bones.
fn binding_joint(skeleton: &mut RenderSkeleton, bone: u16, inverse: [[f32; 4]; 4]) -> Result<u16, String> {
    let original = skeleton.joints.get(bone as usize)
        .ok_or_else(|| "FBX binding joint is out of range".to_owned())?;
    if original.inverse_bind_matrix == inverse { return Ok(bone); }
    if let Some(index) = skeleton.joints.iter().position(|joint|
        joint.parent == Some(u32::from(bone)) &&
        joint.name.starts_with("__freshstl_bind_") &&
        joint.inverse_bind_matrix == inverse
    ) {
        return u16::try_from(index).map_err(|_| "FBX skin joint limit exceeded".to_owned());
    }
    let index = u16::try_from(skeleton.joints.len())
        .map_err(|_| "FBX skin joint limit exceeded".to_owned())?;
    skeleton.joints.push(RenderJoint {
        name: format!("__freshstl_bind_{index}"),
        parent: Some(u32::from(bone)),
        inverse_bind_matrix: inverse,
        local_matrix: identity_matrix(),
    });
    Ok(index)
}

fn skin_weights(
    skin: &ufbx::SkinDeformer,
    control_vertex: usize,
    cluster_joints: &[u16],
) -> Result<([u16; 4], [f32; 4]), String> {
    let skin_vertex = skin
        .vertices
        .get(control_vertex)
        .ok_or_else(|| format!("FBX skin vertex {control_vertex} is missing"))?;

    let mut joints = [0_u16; 4];
    let mut weights = [0.0_f32; 4];
    let mut used = 0usize;
    let mut total = 0.0_f32;

    let begin = skin_vertex.weight_begin as usize;
    let count = skin_vertex.num_weights as usize;

    let end = begin.checked_add(count).ok_or_else(|| "FBX skin weight range overflow".to_owned())?;
    if end > skin.weights.len() { return Err("FBX skin weight range is invalid".to_owned()); }
    for index in begin..end {
        let weight = &skin.weights[index];
        if used >= 4 {
            break;
        }

        let joint_index = *cluster_joints.get(weight.cluster_index as usize)
            .ok_or_else(|| "FBX skin weight references a missing cluster".to_owned())?;

        let value = weight.weight as f32;
        if !value.is_finite() || value <= 0.0 {
            continue;
        }

        joints[used] = joint_index;
        weights[used] = value;
        total += value;
        used += 1;
    }

    if total > f32::EPSILON {
        for weight in &mut weights[..used] {
            *weight /= total;
        }
    }

    Ok((joints, weights))
}

fn matrix_to_render(matrix: ufbx::Matrix) -> [[f32; 4]; 4] {
    [
        [
            matrix.m00 as f32,
            matrix.m10 as f32,
            matrix.m20 as f32,
            0.0,
        ],
        [
            matrix.m01 as f32,
            matrix.m11 as f32,
            matrix.m21 as f32,
            0.0,
        ],
        [
            matrix.m02 as f32,
            matrix.m12 as f32,
            matrix.m22 as f32,
            0.0,
        ],
        [
            matrix.m03 as f32,
            matrix.m13 as f32,
            matrix.m23 as f32,
            1.0,
        ],
    ]
}

fn vec3_to_f32(value: ufbx::Vec3) -> [f32; 3] {
    [value.x as f32, value.y as f32, value.z as f32]
}

fn normalize_vec3(value: ufbx::Vec3) -> [f32; 3] {
    vec3_to_f32(ufbx::vec3_normalize(value))
}

#[cfg(test)]
mod tests {
    use super::*;

    // Run against the actual locally cached model, not a synthetic triangle.
    // The Windows updater supplies a path only for this targeted test.
    #[test]
    fn cached_builder_fbx_import() {
        let Some(path) = std::env::var_os("FRESHBUILDER_TEST_FBX") else {
            eprintln!("No FRESHBUILDER_TEST_FBX specified; skipping local asset check");
            return;
        };
        let scene = decode_fbx_scene(std::path::PathBuf::from(path)).expect("Cached Builder FBX must decode");
        assert!(scene.vertex_count() > 0);
        assert!(scene.index_count() >= 3);
        let pose = builder_render::SkeletonPose::from_skeleton(&scene.skeleton).expect("Valid rig");
        let palette = pose.palette().expect("Valid skin palette");
        assert!(palette.iter().flatten().flatten().all(|v| v.is_finite()));
        eprintln!("FBX regression passed: {} meshes, {} vertices, {} joints, {} skinned meshes",
            scene.meshes.len(), scene.vertex_count(), scene.joint_count(),
            scene.meshes.iter().filter(|mesh| mesh.skinned).count());
    }

    #[test]
    fn shared_bone_preserves_distinct_mesh_bind_matrices_and_pose() {
        let mut skeleton = RenderSkeleton { joints: vec![RenderJoint {
            name: "Hand".into(), parent: None, inverse_bind_matrix: identity_matrix(),
            local_matrix: identity_matrix(),
        }] };
        let mut other_bind = identity_matrix();
        other_bind[3][0] = 2.0;
        assert_eq!(binding_joint(&mut skeleton, 0, identity_matrix()).unwrap(), 0);
        let other = binding_joint(&mut skeleton, 0, other_bind).unwrap();
        assert_ne!(other, 0);
        assert_eq!(binding_joint(&mut skeleton, 0, other_bind).unwrap(), other);
        let mut pose = builder_render::SkeletonPose::from_skeleton(&skeleton).unwrap();
        let mut moved = identity_matrix();
        moved[3][1] = 3.0;
        pose.set_local_matrix(0, moved).unwrap();
        let palette = pose.palette().unwrap();
        assert_eq!(builder_render::transform_point(palette[0], [0.0; 3]), [0.0, 3.0, 0.0]);
        assert_eq!(builder_render::transform_point(palette[other as usize], [0.0; 3]), [2.0, 3.0, 0.0]);
    }

    #[test]
    fn matrix_conversion_matches_translation_layout() {
        let mut matrix = ufbx::Matrix::identity();
        matrix.m03 = 1.0;
        matrix.m13 = 2.0;
        matrix.m23 = 3.0;

        let converted = matrix_to_render(matrix);
        assert_eq!(converted[3], [1.0, 2.0, 3.0, 1.0]);
    }

    #[test]
    fn missing_fbx_returns_a_readable_error() {
        let error = decode_fbx_scene("definitely-missing-fresh-builder.fbx")
            .unwrap_err();
        assert!(error.contains("Failed to decode FBX"));
    }
}
