#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-${ROOT_DIR}/build/Release}"
CROSS_COMPILE="${CROSS_COMPILE:-arm-none-eabi-}"
MODBUS_MODEL="${MODBUS_MODEL:-0x02}"
CC="${CROSS_COMPILE}gcc"
OBJCOPY="${CROSS_COMPILE}objcopy"
SIZE="${CROSS_COMPILE}size"

for tool in "$CC" "$OBJCOPY" "$SIZE"; do
	if ! command -v "$tool" >/dev/null 2>&1; then
		echo "Required tool not found: $tool" >&2
		exit 1
	fi
done

LINKER_SCRIPT="${ROOT_DIR}/STM32F103RBTX_FLASH.ld"
if [[ ! -f "$LINKER_SCRIPT" ]]; then
	echo "Linker script not found: $LINKER_SCRIPT" >&2
	exit 1
fi

mkdir -p "${BUILD_DIR}/obj"

INCLUDE_FLAGS=(
	-I"${ROOT_DIR}/Inc"
	-I"${ROOT_DIR}/Drivers/CMSIS/Device/ST/STM32F1xx/Include"
	-I"${ROOT_DIR}/Drivers/CMSIS/Include"
	-I"${ROOT_DIR}/Drivers/STM32F1xx_HAL_Driver/Inc/Legacy"
	-I"${ROOT_DIR}/Drivers/STM32F1xx_HAL_Driver/Inc"
)

COMMON_FLAGS=(
	-mcpu=cortex-m3
	-mthumb
	-ffunction-sections
	-fdata-sections
	-fno-common
	-Wall
	-O3
	-std=gnu11
	-DUSE_HAL_DRIVER
	-DMODBUS_MODEL=${MODBUS_MODEL}
	-DSTM32F103xE
)

OBJECTS=()
while IFS= read -r -d '' source; do
	relative_path="${source#"${ROOT_DIR}/"}"
	object_name="${relative_path//\//_}"
	object_path="${BUILD_DIR}/obj/${object_name%.c}.o"
	"$CC" "${COMMON_FLAGS[@]}" "${INCLUDE_FLAGS[@]}" -c "$source" -o "$object_path"
	OBJECTS+=("$object_path")
done < <(find "${ROOT_DIR}/Src" "${ROOT_DIR}/Drivers/STM32F1xx_HAL_Driver/Src" -type f -name '*.c' -print0 | sort -z)

while IFS= read -r -d '' source; do
	object_name="${source##*/}"
	object_path="${BUILD_DIR}/obj/${object_name%.s}.o"
	"$CC" -mcpu=cortex-m3 -mthumb -x assembler-with-cpp -c "$source" -o "$object_path"
	OBJECTS+=("$object_path")
done < <(find "${ROOT_DIR}/Startup" -type f -name '*.s' -print0 | sort -z)

if [[ ${#OBJECTS[@]} -eq 0 ]]; then
	echo "No firmware source files found" >&2
	exit 1
fi

ELF_FILE="${BUILD_DIR}/eBoxK2.elf"
"$CC" "${COMMON_FLAGS[@]}" -T "$LINKER_SCRIPT" "${OBJECTS[@]}" \
	-Wl,--gc-sections \
	-Wl,-Map="${BUILD_DIR}/eBoxK2.map" \
	--specs=nano.specs \
	--specs=nosys.specs \
	-Wl,--start-group -lc -lm -Wl,--end-group \
	-o "$ELF_FILE"

"$SIZE" "$ELF_FILE"
rm -f "${BUILD_DIR}/eBoxK2.hex" "${BUILD_DIR}/eBoxK2.bin"

if ! "$OBJCOPY" -O ihex "$ELF_FILE" "${BUILD_DIR}/eBoxK2.hex"; then
	rm -f "${BUILD_DIR}/eBoxK2.hex"
	echo "Warning: failed to create ${BUILD_DIR}/eBoxK2.hex" >&2
	fi

if ! "$OBJCOPY" -O binary "$ELF_FILE" "${BUILD_DIR}/eBoxK2.bin"; then
	rm -f "${BUILD_DIR}/eBoxK2.bin"
	echo "Warning: failed to create ${BUILD_DIR}/eBoxK2.bin" >&2
	fi

HAS_FIRMWARE_IMAGE=false
for firmware_image in "${BUILD_DIR}/eBoxK2.bin" "${BUILD_DIR}/eBoxK2.hex"; do
	if [[ -s "$firmware_image" ]]; then
		ls -lh "$firmware_image"
		HAS_FIRMWARE_IMAGE=true
	fi
done

if [[ "$HAS_FIRMWARE_IMAGE" != true ]]; then
	echo "No non-empty firmware .bin or .hex file was created." >&2
	exit 1
fi

echo "Firmware built in ${BUILD_DIR}"