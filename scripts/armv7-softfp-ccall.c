/* Exercise the Android armeabi-v7a base PCS and its floating-point hardware. */
#if !defined(__ANDROID__) || !defined(__ARM_EABI__)
#error "this helper must be built for Android ARM EABI"
#endif
#if !defined(__ARM_FP) || __ARM_FP == 0 || defined(__ARM_PCS_VFP)
#error "expected ARMv7 softfp PCS with hardware floating point"
#endif

typedef struct {
	float left;
	float right;
} pair_f32;

float softfp_add_f32(float left, float right)
{
	return left + right;
}

double softfp_add_f64(double left, double right)
{
	return left + right;
}

pair_f32 softfp_adjust_pair(pair_f32 value)
{
	value.left += 1.0f;
	value.right += 2.0f;
	return value;
}

float softfp_invoke_f32(float (*callback)(float), float value)
{
	return callback(value) + 0.5f;
}

double softfp_invoke_f64(double (*callback)(double), double value)
{
	return callback(value) + 0.25;
}
