use builder_core::BuilderHistory;
#[cfg(test)]
use builder_core::PoseState;
use flutter_rust_bridge::frb;
use std::{collections::BTreeMap, sync::Mutex};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BridgeRigMode {
    None,
    Ik,
    Fk,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct BridgeEuler {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct BridgePoint3 {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

#[derive(Clone, Debug, PartialEq)]
struct RigPose {
    mode: BridgeRigMode,
    selected_bone: Option<String>,
    selected_effector: Option<String>,
    preset_name: Option<String>,
    preset: BTreeMap<String, BridgeEuler>,
    fk: BTreeMap<String, BridgeEuler>,
    ik: BTreeMap<String, RigIkTarget>,
    hand_open: f32,
}

impl RigPose {
    fn new() -> Self {
        Self {
            mode: BridgeRigMode::None,
            selected_bone: None,
            selected_effector: None,
            preset_name: None,
            preset: BTreeMap::new(),
            fk: BTreeMap::new(),
            ik: BTreeMap::new(),
            hand_open: 1.0,
        }
    }
}

#[derive(Clone, Debug)]
pub struct BridgeRigState {
    pub mode: BridgeRigMode,
    pub selected_bone: Option<String>,
    pub selected_effector: Option<String>,
    pub selected_fk_rotation: Option<BridgeEuler>,
    pub hand_open: f32,
    pub can_undo: bool,
    pub can_redo: bool,
    pub gesture_active: bool,
}

#[derive(Clone, Debug)]
pub struct BridgeFkRotation {
    pub bone: String,
    pub rotation: BridgeEuler,
}

#[derive(Clone, Debug, PartialEq)]
struct RigIkTarget {
    upper: String,
    lower: String,
    end: String,
    target: BridgePoint3,
    pole: BridgePoint3,
}

#[derive(Clone, Debug)]
pub struct BridgeIkTarget {
    pub effector: String,
    pub upper: String,
    pub lower: String,
    pub end: String,
    pub target: BridgePoint3,
    pub pole: BridgePoint3,
}

#[derive(Clone, Debug)]
pub struct BridgeRigPoseSnapshot {
    pub mode: BridgeRigMode,
    pub selected_bone: Option<String>,
    pub selected_effector: Option<String>,
    pub preset_name: Option<String>,
    pub preset: Vec<BridgeFkRotation>,
    pub fk: Vec<BridgeFkRotation>,
    pub ik: Vec<BridgeIkTarget>,
    pub hand_open: f32,
}

#[frb(opaque)]
pub struct NativeRigSession {
    history: Mutex<BuilderHistory<RigPose>>,
    gesture_active: Mutex<bool>,
}

impl NativeRigSession {
    pub fn create() -> Self {
        Self {
            history: Mutex::new(BuilderHistory::new(RigPose::new())),
            gesture_active: Mutex::new(false),
        }
    }

    pub fn state(&self) -> Result<BridgeRigState, String> {
        let history = self.history.lock().map_err(|_| "Rig history lock was poisoned")?;
        let gesture_active = *self.gesture_active.lock().map_err(|_| "Rig gesture lock was poisoned")?;
        Ok(state_from_history(&history, gesture_active))
    }

    pub fn reset(&self) -> Result<BridgeRigState, String> {
        let mut history = self
            .history
            .lock()
            .map_err(|_| "Rig history lock was poisoned")?;
        *history = BuilderHistory::new(RigPose::new());
        *self
            .gesture_active
            .lock()
            .map_err(|_| "Rig gesture lock was poisoned")? = false;
        Ok(state_from_history(&history, false))
    }

    pub fn pose_snapshot(&self) -> Result<BridgeRigPoseSnapshot, String> {
        let history = self
            .history
            .lock()
            .map_err(|_| "Rig history lock was poisoned")?;
        let pose = history.current();

        Ok(BridgeRigPoseSnapshot {
            mode: pose.mode,
            selected_bone: pose.selected_bone.clone(),
            selected_effector: pose.selected_effector.clone(),
            preset_name: pose.preset_name.clone(),
            preset: pose.preset.iter().map(|(bone, rotation)| BridgeFkRotation { bone: bone.clone(), rotation: *rotation }).collect(),
            fk: pose
                .fk
                .iter()
                .map(|(bone, rotation)| BridgeFkRotation {
                    bone: bone.clone(),
                    rotation: *rotation,
                })
                .collect(),
            ik: pose
                .ik
                .iter()
                .map(|(effector, command)| BridgeIkTarget {
                    effector: effector.clone(),
                    upper: command.upper.clone(),
                    lower: command.lower.clone(),
                    end: command.end.clone(),
                    target: command.target,
                    pole: command.pole,
                })
                .collect(),
            hand_open: pose.hand_open,
        })
    }

    /// Preset selection is a single committed operation, not one undo per bone.
    pub fn apply_preset(&self, name: Option<String>, rotations: Vec<BridgeFkRotation>) -> Result<BridgeRigState, String> {
        if rotations.iter().any(|r| r.bone.trim().is_empty() || [r.rotation.x,r.rotation.y,r.rotation.z].iter().any(|v| !v.is_finite())) {
            return Err("Invalid preset bone rotation".into());
        }
        self.replace_committed(|pose| {
            *pose = RigPose::new();
            pose.preset_name = name;
            pose.preset = rotations.into_iter().map(|r| (r.bone,r.rotation)).collect();
        })
    }

    pub fn set_mode(&self, mode: BridgeRigMode) -> Result<BridgeRigState, String> {
        self.replace_committed(|pose| pose.mode = mode)
    }

    pub fn select_bone(&self, bone: Option<String>) -> Result<BridgeRigState, String> {
        self.replace_committed(|pose| pose.selected_bone = bone.filter(|name| !name.trim().is_empty()))
    }

    pub fn select_effector(&self, effector: Option<String>) -> Result<BridgeRigState, String> {
        self.replace_committed(|pose| {
            pose.selected_effector = effector.filter(|name| !name.trim().is_empty());
        })
    }

    pub fn set_hand_open(&self, open: bool) -> Result<BridgeRigState, String> {
        self.replace_committed(|pose| pose.hand_open = if open { 1.0 } else { 0.0 })
    }

    pub fn begin_gesture(&self) -> Result<BridgeRigState, String> {
        let mut history = self.history.lock().map_err(|_| "Rig history lock was poisoned")?;
        history.begin_transient();
        *self.gesture_active.lock().map_err(|_| "Rig gesture lock was poisoned")? = true;
        Ok(state_from_history(&history, true))
    }

    pub fn update_fk_rotation(
        &self,
        bone: String,
        x: f32,
        y: f32,
        z: f32,
    ) -> Result<BridgeRigState, String> {
        if bone.trim().is_empty() || !x.is_finite() || !y.is_finite() || !z.is_finite() {
            return Err("FK rotation requires a bone name and finite Euler values".to_owned());
        }
        self.replace_transient(|pose| {
            pose.mode = BridgeRigMode::Fk;
            pose.selected_bone = Some(bone.clone());
            pose.fk.insert(bone, BridgeEuler { x, y, z });
        })
    }

    pub fn update_ik_target(
        &self,
        effector: String,
        upper: String,
        lower: String,
        end: String,
        target_x: f32,
        target_y: f32,
        target_z: f32,
        pole_x: f32,
        pole_y: f32,
        pole_z: f32,
    ) -> Result<BridgeRigState, String> {
        if effector.trim().is_empty()
            || upper.trim().is_empty()
            || lower.trim().is_empty()
            || end.trim().is_empty()
        {
            return Err("IK target requires effector and complete chain names".to_owned());
        }

        let values = [target_x, target_y, target_z, pole_x, pole_y, pole_z];
        if values.iter().any(|value| !value.is_finite()) {
            return Err("IK target and pole coordinates must be finite".to_owned());
        }

        self.replace_transient(|pose| {
            pose.mode = BridgeRigMode::Ik;
            pose.selected_effector = Some(effector.clone());
            pose.ik.insert(
                effector,
                RigIkTarget {
                    upper,
                    lower,
                    end,
                    target: BridgePoint3 {
                        x: target_x,
                        y: target_y,
                        z: target_z,
                    },
                    pole: BridgePoint3 {
                        x: pole_x,
                        y: pole_y,
                        z: pole_z,
                    },
                },
            );
        })
    }

    pub fn commit_gesture(&self) -> Result<BridgeRigState, String> {
        let mut history = self.history.lock().map_err(|_| "Rig history lock was poisoned")?;
        history.commit_transient();
        *self.gesture_active.lock().map_err(|_| "Rig gesture lock was poisoned")? = false;
        Ok(state_from_history(&history, false))
    }

    pub fn cancel_gesture(&self) -> Result<BridgeRigState, String> {
        let mut history = self.history.lock().map_err(|_| "Rig history lock was poisoned")?;
        history.cancel_transient();
        *self.gesture_active.lock().map_err(|_| "Rig gesture lock was poisoned")? = false;
        Ok(state_from_history(&history, false))
    }

    pub fn undo(&self) -> Result<BridgeRigState, String> {
        let mut history = self.history.lock().map_err(|_| "Rig history lock was poisoned")?;
        history.undo();
        *self.gesture_active.lock().map_err(|_| "Rig gesture lock was poisoned")? = false;
        Ok(state_from_history(&history, false))
    }

    pub fn redo(&self) -> Result<BridgeRigState, String> {
        let mut history = self.history.lock().map_err(|_| "Rig history lock was poisoned")?;
        history.redo();
        *self.gesture_active.lock().map_err(|_| "Rig gesture lock was poisoned")? = false;
        Ok(state_from_history(&history, false))
    }

    #[cfg(test)]
    fn pose_state(&self, rig_signature: Option<String>) -> Result<PoseState, String> {
        let history = self.history.lock().map_err(|_| "Rig history lock was poisoned")?;
        Ok(PoseState {
            rig_signature,
            hand_open: history.current().hand_open,
        })
    }

    fn replace_committed(&self, edit: impl FnOnce(&mut RigPose)) -> Result<BridgeRigState, String> {
        let mut history = self.history.lock().map_err(|_| "Rig history lock was poisoned")?;
        let mut next = history.current().clone();
        edit(&mut next);
        history.replace(next);
        *self.gesture_active.lock().map_err(|_| "Rig gesture lock was poisoned")? = false;
        Ok(state_from_history(&history, false))
    }

    fn replace_transient(&self, edit: impl FnOnce(&mut RigPose)) -> Result<BridgeRigState, String> {
        let mut history = self.history.lock().map_err(|_| "Rig history lock was poisoned")?;
        let mut active = self.gesture_active.lock().map_err(|_| "Rig gesture lock was poisoned")?;
        if !*active {
            history.begin_transient();
            *active = true;
        }
        let mut next = history.current().clone();
        edit(&mut next);
        history.replace_transient(next);
        Ok(state_from_history(&history, true))
    }
}

fn state_from_history(history: &BuilderHistory<RigPose>, gesture_active: bool) -> BridgeRigState {
    let pose = history.current();
    let selected_fk_rotation = pose
        .selected_bone
        .as_ref()
        .and_then(|bone| pose.fk.get(bone))
        .copied();

    BridgeRigState {
        mode: pose.mode,
        selected_bone: pose.selected_bone.clone(),
        selected_effector: pose.selected_effector.clone(),
        selected_fk_rotation,
        hand_open: pose.hand_open,
        can_undo: history.can_undo(),
        can_redo: history.can_redo(),
        gesture_active,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preset_is_one_undo_step_and_retained_in_custom_pose() {
        let rig=NativeRigSession::create();
        rig.apply_preset(Some("Wave".into()),vec![BridgeFkRotation { bone:"RightArm".into(),rotation:BridgeEuler{x:0.3,y:0.2,z:0.1} }]).unwrap();
        assert_eq!(rig.pose_snapshot().unwrap().preset.len(),1);
        rig.begin_gesture().unwrap();
        rig.update_fk_rotation("RightArm".into(),0.2,0.0,0.0).unwrap();
        rig.commit_gesture().unwrap();
        rig.undo().unwrap();
        assert_eq!(rig.pose_snapshot().unwrap().preset_name.as_deref(),Some("Wave"));
        assert!(rig.pose_snapshot().unwrap().fk.is_empty());
        rig.undo().unwrap();
        assert!(rig.pose_snapshot().unwrap().preset.is_empty());
        rig.redo().unwrap();
        assert_eq!(rig.pose_snapshot().unwrap().preset.len(),1);
    }

    #[test]
    fn fk_drag_commits_as_one_undo_step() {
        let rig = NativeRigSession::create();
        rig.begin_gesture().unwrap();
        rig.update_fk_rotation("LeftArm".into(), 0.1, 0.0, 0.0).unwrap();
        rig.update_fk_rotation("LeftArm".into(), 0.2, 0.0, 0.0).unwrap();
        let committed = rig.commit_gesture().unwrap();
        assert!(committed.can_undo);
        assert!(!committed.gesture_active);

        let undone = rig.undo().unwrap();
        assert!(!undone.can_undo);
    }

    #[test]
    fn ik_and_fk_are_mutually_explicit_modes() {
        let rig = NativeRigSession::create();
        let fk = rig.update_fk_rotation("Spine".into(), 0.0, 0.1, 0.0).unwrap();
        assert_eq!(fk.mode, BridgeRigMode::Fk);
        rig.commit_gesture().unwrap();

        let ik = rig
            .update_ik_target(
                "LeftFoot".into(),
                "LeftUpLeg".into(),
                "LeftLeg".into(),
                "LeftFoot".into(),
                0.0,
                0.0,
                1.0,
                0.0,
                1.0,
                0.0,
            )
            .unwrap();
        assert_eq!(ik.mode, BridgeRigMode::Ik);
    }

    #[test]
    fn reset_clears_pose_history_and_selection() {
        let rig = NativeRigSession::create();
        rig.update_fk_rotation("Spine".into(), 0.2, 0.0, 0.0)
            .unwrap();
        rig.commit_gesture().unwrap();
        rig.set_hand_open(false).unwrap();

        let state = rig.reset().unwrap();
        assert_eq!(state.mode, BridgeRigMode::None);
        assert!(state.selected_bone.is_none());
        assert!(state.selected_effector.is_none());
        assert!(state.selected_fk_rotation.is_none());
        assert!(state.hand_open > 0.5);
        assert!(!state.can_undo);
        assert!(!state.can_redo);
    }

    #[test]
    fn bridge_state_exposes_selected_fk_rotation() {
        let rig = NativeRigSession::create();
        rig.select_bone(Some("Spine".into())).unwrap();
        rig.update_fk_rotation("Spine".into(), 0.1, 0.2, 0.3)
            .unwrap();

        let state = rig.state().unwrap();
        let rotation = state.selected_fk_rotation.expect("selected FK rotation");
        assert!((rotation.x - 0.1).abs() < 1.0e-6);
        assert!((rotation.y - 0.2).abs() < 1.0e-6);
        assert!((rotation.z - 0.3).abs() < 1.0e-6);
    }

    #[test]
    fn pose_snapshot_tracks_fk_undo_and_redo() {
        let rig = NativeRigSession::create();
        rig.update_fk_rotation("LeftArm".into(), 0.25, 0.0, 0.0)
            .unwrap();
        rig.commit_gesture().unwrap();

        let snapshot = rig.pose_snapshot().unwrap();
        assert_eq!(snapshot.fk.len(), 1);
        assert_eq!(snapshot.fk[0].bone, "LeftArm");
        assert!((snapshot.fk[0].rotation.x - 0.25).abs() < 1.0e-6);

        rig.undo().unwrap();
        assert!(rig.pose_snapshot().unwrap().fk.is_empty());

        rig.redo().unwrap();
        assert_eq!(rig.pose_snapshot().unwrap().fk.len(), 1);
    }

    #[test]
    fn ik_snapshot_keeps_chain_and_pole_for_undo_redo_resync() {
        let rig = NativeRigSession::create();
        rig.update_ik_target(
            "LeftFoot".into(),
            "LeftUpLeg".into(),
            "LeftLeg".into(),
            "LeftFoot".into(),
            0.2,
            0.1,
            0.0,
            0.0,
            0.0,
            1.0,
        )
        .unwrap();
        rig.commit_gesture().unwrap();

        let snapshot = rig.pose_snapshot().unwrap();
        assert_eq!(snapshot.ik.len(), 1);
        assert_eq!(snapshot.ik[0].upper, "LeftUpLeg");
        assert_eq!(snapshot.ik[0].lower, "LeftLeg");
        assert_eq!(snapshot.ik[0].end, "LeftFoot");
        assert!((snapshot.ik[0].pole.z - 1.0).abs() < 1.0e-6);
    }

    #[test]
    fn selected_ik_effector_is_part_of_authoritative_state() {
        let rig = NativeRigSession::create();
        let state = rig.select_effector(Some("LeftFoot".into())).unwrap();
        assert_eq!(state.selected_effector.as_deref(), Some("LeftFoot"));
        assert_eq!(
            rig.pose_snapshot().unwrap().selected_effector.as_deref(),
            Some("LeftFoot")
        );
    }

    #[test]
    fn hand_state_is_exportable_to_design_pose() {
        let rig = NativeRigSession::create();
        rig.set_hand_open(false).unwrap();
        let pose = rig.pose_state(Some("rig-v3".into())).unwrap();
        assert_eq!(pose.hand_open, 0.0);
        assert_eq!(pose.rig_signature.as_deref(), Some("rig-v3"));
    }
}
