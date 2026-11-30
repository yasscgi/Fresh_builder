struct Camera {
    view_proj: mat4x4<f32>,
};

struct JointPalette {
    matrices: array<mat4x4<f32>>,
};

struct Model {
    matrix: mat4x4<f32>,
};

@group(0) @binding(0)
var<uniform> camera: Camera;

@group(1) @binding(0)
var<storage, read> joint_palette: JointPalette;

@group(2) @binding(0)
var<uniform> model: Model;

@group(3) @binding(0)
var<uniform> material_color: vec4<f32>;

struct VertexIn {
    @location(0) position: vec3<f32>,
    @location(1) normal: vec3<f32>,
    @location(2) uv: vec2<f32>,
    @location(3) joints: vec4<u32>,
    @location(4) weights: vec4<f32>,
};

struct VertexOut {
    @builtin(position) clip_position: vec4<f32>,
    @location(0) normal: vec3<f32>,
};

fn identity_matrix() -> mat4x4<f32> {
    return mat4x4<f32>(
        vec4<f32>(1.0, 0.0, 0.0, 0.0),
        vec4<f32>(0.0, 1.0, 0.0, 0.0),
        vec4<f32>(0.0, 0.0, 1.0, 0.0),
        vec4<f32>(0.0, 0.0, 0.0, 1.0),
    );
}

fn zero_matrix() -> mat4x4<f32> {
    return mat4x4<f32>(
        vec4<f32>(0.0),
        vec4<f32>(0.0),
        vec4<f32>(0.0),
        vec4<f32>(0.0),
    );
}

fn skin_matrix(input: VertexIn) -> mat4x4<f32> {
    let joint_count = arrayLength(&joint_palette.matrices);
    var skin = zero_matrix();
    var total_weight = 0.0;

    if input.weights.x > 0.0 && input.joints.x < joint_count {
        skin = skin + joint_palette.matrices[input.joints.x] * input.weights.x;
        total_weight = total_weight + input.weights.x;
    }
    if input.weights.y > 0.0 && input.joints.y < joint_count {
        skin = skin + joint_palette.matrices[input.joints.y] * input.weights.y;
        total_weight = total_weight + input.weights.y;
    }
    if input.weights.z > 0.0 && input.joints.z < joint_count {
        skin = skin + joint_palette.matrices[input.joints.z] * input.weights.z;
        total_weight = total_weight + input.weights.z;
    }
    if input.weights.w > 0.0 && input.joints.w < joint_count {
        skin = skin + joint_palette.matrices[input.joints.w] * input.weights.w;
        total_weight = total_weight + input.weights.w;
    }

    if total_weight <= 0.00000001 {
        return identity_matrix();
    }
    return skin * (1.0 / total_weight);
}

// Use the inverse-transpose of the blended skin/model linear transform.
// Cofactors avoid a full inverse and keep normals correct under scale,
// mirrored transforms and non-orthogonal blended joint matrices.
fn transform_normal(m: mat4x4<f32>, normal: vec3<f32>) -> vec3<f32> {
    let a = m[0].xyz;
    let b = m[1].xyz;
    let c = m[2].xyz;
    let cof = mat3x3<f32>(cross(b,c),cross(c,a),cross(a,b));
    let det = dot(a,cross(b,c));
    let value = (cof * normal) * select(-1.0,1.0,det >= 0.0);
    if dot(value,value) > 1e-20 {
        return normalize(value);
    }
    let fallback = (m * vec4<f32>(normal,0.0)).xyz;
    if dot(fallback,fallback) > 1e-20 {
        return normalize(fallback);
    }
    return vec3<f32>(0.0,1.0,0.0);
}

@vertex
fn vs_main(input: VertexIn) -> VertexOut {
    var out: VertexOut;
    let skin = skin_matrix(input);
    let skinned_position = skin * vec4<f32>(input.position, 1.0);
    let world_position = model.matrix * skinned_position;
    let world_normal = transform_normal(model.matrix * skin,input.normal);

    out.clip_position = camera.view_proj * world_position;
    if dot(world_normal, world_normal) > 0.00000001 {
        out.normal = normalize(world_normal);
    } else {
        out.normal = input.normal;
    }
    return out;
}

@fragment
fn fs_main(input: VertexOut, @builtin(front_facing) front: bool) -> @location(0) vec4<f32> {
    // Camera-relative soft studio lighting, with hemisphere fill. The
    // viewport remains readable from every orbit angle, without changing
    // the actual stored material colors.
    let view = normalize(-vec3<f32>(camera.view_proj[0].w,camera.view_proj[1].w,camera.view_proj[2].w));
    let world_up = vec3<f32>(0.0,1.0,0.0);
    let ref_up = select(world_up,vec3<f32>(0.0,0.0,1.0),abs(dot(view,world_up)) > 0.98);
    let right = normalize(cross(ref_up,view));
    let up = normalize(cross(view,right));
    let n = normalize(select(-input.normal,input.normal,front));
    let key = normalize(view * 0.80 + up * 0.75 - right * 0.45);
    let fill = normalize(view * 0.65 + right * 0.85 + up * 0.12);
    let rim = normalize(-view * 0.70 + up * 0.60 + right * 0.25);
    let hemi = mix(0.36,0.53,clamp(n.y*0.5+0.5,0.0,1.0));
    let lighting = hemi + 0.34*max(dot(n,key),0.0)
        + 0.16*max(dot(n,fill),0.0) + 0.12*max(dot(n,rim),0.0);
    let half_vector = normalize(key+view);
    let specular = 0.075 * pow(max(dot(n,half_vector),0.0),24.0);
    let base = clamp(material_color.rgb,vec3<f32>(0.0),vec3<f32>(1.0));
    return vec4<f32>(clamp(base*lighting+vec3<f32>(specular),vec3<f32>(0.0),vec3<f32>(1.0)),1.0);
}
