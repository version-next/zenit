//! Compatibility aliases for the platform glass material model.
const model = @import("core").ui_core.internal.glass_profile;

pub const GlassIdiom = model.GlassIdiom;
pub const Baseline = model.Baseline;
pub const CoatingModel = model.CoatingModel;
pub const ClearCoating = model.ClearCoating;
pub const RimTarget = model.RimTarget;
pub const TintAmountCoating = model.TintAmountCoating;
pub const lerpCoating = model.lerpCoating;
pub const CompactCoating = model.CompactCoating;
pub const MaterialFamily = model.MaterialFamily;
pub const MaterialFn = model.MaterialFn;
pub const FamilyParams = model.FamilyParams;
pub const MaterializeParams = model.MaterializeParams;
pub const PressParams = model.PressParams;
pub const InactiveParams = model.InactiveParams;
pub const GlassProfile = model.GlassProfile;
pub const macos = model.macos;
pub const macos27 = model.macos27;
pub const ios = model.ios;
pub const GlassBoxReadability = model.GlassBoxReadability;
pub const GlassEffectStyle = model.GlassEffectStyle;
pub const GlassBoxEmphasis = model.GlassBoxEmphasis;
pub const ResolvedGlassBoxStyle = model.ResolvedGlassBoxStyle;
pub const fittedMaterial = model.fittedMaterial;
pub const lerpColor = model.lerpColor;

pub const NativeBlur = model.NativeBlur;
pub const nativeBlur = model.nativeBlur;
pub const nativeBlurFamily = model.nativeBlurFamily;
pub const nativeLensScale = model.nativeLensScale;
