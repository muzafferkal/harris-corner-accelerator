#!/usr/bin/env python3
"""Generate exact-contract-bound SystemC/SystemVerilog metadata and adapters."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import sys


ROOT = Path(__file__).resolve().parents[1]
GENERATOR = "harris-generator/3"

# This is deliberately an exact-snapshot backend, not a general HLS compiler.
# A contract edit must be paired with a reviewed backend/template change and an
# explicit update of the corresponding digest below.  This prevents a valid but
# unsupported IR edit from silently receiving fresh generated banners.
SUPPORTED_CONTRACT_HASHES = {
    "scan": "abc5f6cd223ec2bae67648fd0be5b8f91dcfbe5f041b5c252b3b3edcfaf71b06",
    "subpixel": "d4a7ce7db7d3dac0663b2583308e428c1010f2a044251678f08c970a0f84cd27",
    "composition": "fef3d30f83da0df655457bc6dea0d1b8b6b8615702b32ab1df18d2505014fbc1",
    "domain": "0934ab4c6f53bc54bc89e3df6e2cc7d1eb0f9a194480afaa6aceaef886239838",
    "interface": "2377c0065d81c2d12f58452dc5a802e79b4b2f31bfb11e8aa358054c9c94749d",
}

SCAN_STAGE_MAP = {
    "pixel_rows.read": 0,
    "pixel_rows.write": 0,
    "pixel.window": 1,
    "sobel.diff": 2,
    "sobel.sum": 3,
    "gradient.products": 4,
    "tensor_rows.read": 5,
    "tensor_rows.write": 5,
    "tensor.row_sums": 6,
    "tensor.final_sums": 7,
    "response.prep": 8,
    "response.mul_partial": 9,
    "response.mul_reduce0": 10,
    "response.mul_reduce1": 11,
    "response.det_k1": 12,
    "response.k2": 13,
    "response.finish": 14,
    "response_rows.read": 15,
    "response_rows.write": 15,
    "nms.window": 16,
    "nms.compare": 17,
    "nms.reduce": 18,
    "candidate.publish": 19,
}


def canonical_hash(document: dict) -> str:
    encoded = json.dumps(document, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(encoded).hexdigest()


def read_object(path: Path) -> dict:
    document = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(document, dict):
        raise ValueError(f"{path}: top level must be an object")
    return document


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(f"unsupported schedule/backend contract: {message}")


def operation_stages(schedule: dict) -> dict[str, int]:
    operations = schedule.get("operations")
    require(isinstance(operations, list), "operations must be an array")
    result: dict[str, int] = {}
    for operation in operations:
        require(isinstance(operation, dict), "each operation must be an object")
        identifier = operation.get("id")
        stage = operation.get("stage")
        latency = operation.get("latency")
        require(isinstance(identifier, str), "operation id must be a string")
        require(isinstance(stage, int) and not isinstance(stage, bool),
                f"operation {identifier} stage must be an integer")
        require(latency == 1 or identifier == "subpixel.divide_pack",
                f"operation {identifier} has an unimplemented latency")
        require(identifier not in result, f"duplicate operation {identifier}")
        result[identifier] = stage
    return result


def validate_backend_contract(scan: dict, subpixel: dict,
                              composition: dict, domain: dict,
                              interface: dict) -> None:
    """Fail closed if a contract change is not implemented by the templates.

    The RTL files are a project-specific backend, not a generic HLS compiler.
    Exact canonical digests cover operation semantics, dependencies, resources,
    geometry/capacity, actor composition, count-last behavior, and MMIO/DMA.
    """
    documents = {
        "scan": scan,
        "subpixel": subpixel,
        "composition": composition,
        "domain": domain,
        "interface": interface,
    }
    for name, document in documents.items():
        require(canonical_hash(document) == SUPPORTED_CONTRACT_HASHES[name],
                f"{name} contract differs from the reviewed backend snapshot")

    require(scan.get("initiation_interval") == 1, "scan II must be one")
    require(scan.get("no_stall_latency_cycles") == 20,
            "scan latency must be 20")
    require(operation_stages(scan) == SCAN_STAGE_MAP,
            "scan operation/stage map differs from the implemented backend")
    scan_types = scan.get("types", {})
    require(scan_types.get("candidate", {}).get("kind") == "bits" and
            scan_types.get("candidate", {}).get("width") == 253 and
            scan_types.get("candidate", {}).get("storage_width") == 256 and
            scan_types.get("candidate", {}).get("fields") ==
            composition.get("token_types", {}).get("corner_candidate", {}).get("fields"),
            "scan candidate type/layout must match the composition token")
    require(scan_types.get("command_id") == {"kind": "uint", "width": 16},
            "scan command ID must be unsigned 16-bit")
    scan_control = scan.get("control", {})
    require(scan_control.get("global_stall") is True,
            "scan backend requires one global stall enable")
    require(scan_control.get("spatial_lookahead_rows") == 4 and
            scan_control.get("spatial_lookahead_columns") == 4,
            "scan backend implements four-row/four-column lookahead")

    require(subpixel.get("initiation_interval") == 7,
            "subpixel II must be seven")
    require(subpixel.get("no_stall_latency_cycles") == 7,
            "subpixel latency must be seven")
    require(operation_stages(subpixel) == {"subpixel.divide_pack": 0},
            "subpixel operation map differs from the implemented backend")
    subpixel_operation = subpixel["operations"][0]
    require(subpixel_operation.get("latency") == 7,
            "subpixel divider operation latency must be seven")
    subpixel_types = subpixel.get("types", {})
    require(subpixel_types.get("candidate") == scan_types.get("candidate"),
            "actors disagree on candidate type")
    require(subpixel_types.get("coordinate") == {
        "kind": "ufixed", "width": 16, "fraction_bits": 6},
        "external coordinate must be 16-bit UQ10.6")
    require(subpixel_types.get("command_id") == {"kind": "uint", "width": 16},
            "subpixel command ID must be unsigned 16-bit")
    require(subpixel_types.get("point") == {
        "kind": "bits",
        "width": 48,
        "fields": [
            {"name": "x_uq10p6", "width": 16},
            {"name": "y_uq10p6", "width": 16},
            {"name": "command_id", "width": 16},
        ],
    }, "point token must be two UQ10.6 coordinates plus a 16-bit command ID")

    formats = domain.get("fixed_formats", {})
    require(formats.get("coordinate_uq10_6", {}).get("storage_bits") == 16 and
            formats.get("coordinate_uq10_6", {}).get("integer_bits") == 10 and
            formats.get("coordinate_uq10_6", {}).get("fractional_bits") == 6,
            "domain must define 16-bit UQ10.6")
    require(domain.get("capacity_bounds", [{}])[0].get("output_capacity") == 33338,
            "domain output capacity must match the implemented 16-bit ABI")

    token = composition.get("token_types", {}).get("corner_candidate", {})
    require(token.get("width_bits") == 256 and
            token.get("meaningful_bits") == 253 and
            token.get("reserved_zero_range") == {"lsb": 253, "msb": 255},
            "composition candidate padding contract differs from RTL")
    require(token.get("fields") == [
        {"name": "x", "width": 10},
        {"name": "y", "width": 9},
        {"name": "x_numerator", "width": 54},
        {"name": "x_denominator", "width": 54},
        {"name": "x_negative", "width": 1},
        {"name": "y_numerator", "width": 54},
        {"name": "y_denominator", "width": 54},
        {"name": "y_negative", "width": 1},
        {"name": "command_id", "width": 16},
    ], "composition candidate field order/widths differ from RTL packing")
    channels = composition.get("channels")
    require(isinstance(channels, list) and len(channels) == 1,
            "backend implements exactly one actor channel")
    channel = channels[0]
    require(channel.get("id") == "candidate_fifo" and
            channel.get("from_actor") == "scan" and
            channel.get("to_actor") == "subpixel" and
            channel.get("depth") == 256 and
            channel.get("overflow_policy") == "backpressure" and
            channel.get("fall_through") is False and
            channel.get("from_interface") == "candidate_out" and
            channel.get("to_interface") == "candidate_in" and
            channel.get("empty_push_to_output_valid_latency_cycles") == 1 and
            channel.get("full_pop_allows_same_cycle_push") is False,
            "candidate FIFO must be depth 256, backpressured, non-fall-through")
    command = composition.get("command", {})
    require(command.get("transaction_id_type") == "command_id" and
            command.get("transaction_id_width_bits") == 16 and
            command.get("nonzero_mmio_upper_bits") == "reject",
            "composition command-ID contract differs from CPU/MMIO/RTL")
    require(interface.get("schema") == "accelerator-interface/1" and
            interface.get("coordinate_format", {}).get("name") == "UQ10.6" and
            interface.get("host", {}).get("isa") == "riscv" and
            interface.get("dma_master", {}).get("data_width_bits") == 64 and
            interface.get("completion", {}).get("point_payload_before_count") is True,
            "RISC-V MMIO/DMA interface differs from the implemented shell")


def render() -> dict[Path, str]:
    scan = read_object(ROOT / "ir/harris-scan.schedule.json")
    subpixel = read_object(ROOT / "ir/harris-subpixel-uq10p6.schedule.json")
    composition = read_object(ROOT / "ir/harris-composition.json")
    domain = read_object(ROOT / "contract/domain.json")
    interface = read_object(ROOT / "contract/interface-contract.json")
    if scan.get("schema") != "scheduled-accelerator-ir/1":
        raise ValueError("scan schedule schema mismatch")
    if subpixel.get("schema") != "scheduled-accelerator-ir/1":
        raise ValueError("subpixel schedule schema mismatch")
    scan_hash = canonical_hash(scan)
    subpixel_hash = canonical_hash(subpixel)
    actors = composition.get("actors")
    if not isinstance(actors, list) or not all(isinstance(actor, dict) for actor in actors):
        raise ValueError("composition actors must be an array of objects")
    actor_map = {actor.get("id"): actor for actor in actors}
    if actor_map.get("scan", {}).get("schedule_sha256") != scan_hash:
        raise ValueError("composition scan hash is stale")
    if actor_map.get("subpixel", {}).get("schedule_sha256") != subpixel_hash:
        raise ValueError("composition subpixel hash is stale")
    validate_backend_contract(scan, subpixel, composition, domain, interface)
    composition_hash = canonical_hash(composition)
    domain_hash = canonical_hash(domain)
    interface_hash = canonical_hash(interface)

    banner = (
        f"Generated by {GENERATOR}; do not edit.\n"
        f"scan={scan_hash}\nsubpixel={subpixel_hash}\n"
        f"composition={composition_hash}\ndomain={domain_hash}\n"
        f"interface={interface_hash}"
    )
    header = f'''// {banner.replace(chr(10), chr(10) + '// ')}
#ifndef HARRIS_GENERATED_METADATA_H_
#define HARRIS_GENERATED_METADATA_H_

#define HARRIS_GENERATOR_VERSION "{GENERATOR}"
#define HARRIS_SCAN_SCHEDULE_SHA256 "{scan_hash}"
#define HARRIS_SUBPIXEL_SCHEDULE_SHA256 "{subpixel_hash}"
#define HARRIS_COMPOSITION_SHA256 "{composition_hash}"
#define HARRIS_DOMAIN_SHA256 "{domain_hash}"
#define HARRIS_INTERFACE_SHA256 "{interface_hash}"
#define HARRIS_COORDINATE_FRACTION_BITS 6U

#endif
'''
    package = f'''// {banner.replace(chr(10), chr(10) + '// ')}
package harris_schedule_pkg;
  localparam string GENERATOR_VERSION = "{GENERATOR}";
  localparam string SCAN_SCHEDULE_SHA256 = "{scan_hash}";
  localparam string SUBPIXEL_SCHEDULE_SHA256 = "{subpixel_hash}";
  localparam string COMPOSITION_SHA256 = "{composition_hash}";
  localparam string DOMAIN_SHA256 = "{domain_hash}";
  localparam string INTERFACE_SHA256 = "{interface_hash}";
  localparam int unsigned IMAGE_WIDTH = 640;
  localparam int unsigned IMAGE_HEIGHT = 480;
  localparam int unsigned COORDINATE_FRACTION_BITS = 6;
  localparam int unsigned SCAN_PIPELINE_STAGES = {scan['no_stall_latency_cycles']};
  localparam int unsigned SUBPIXEL_LATENCY = {subpixel['no_stall_latency_cycles']};
  localparam int unsigned SUBPIXEL_II = {subpixel['initiation_interval']};
endpackage
'''
    systemc_header = f'''// {banner.replace(chr(10), chr(10) + '// ')}
#ifndef HARRIS_GENERATED_SYSTEMC_H_
#define HARRIS_GENERATED_SYSTEMC_H_

#include <systemc>

#include "harris_stream_model.h"

namespace harris {{

SC_MODULE(HarrisSystemC) {{
  sc_core::sc_in<bool> clk{{"clk"}};
  sc_core::sc_in<bool> reset_n{{"reset_n"}};
  sc_core::sc_in<bool> start{{"start"}};
  sc_core::sc_in<bool> abort{{"abort"}};
  sc_core::sc_in<sc_dt::sc_int<64>> threshold{{"threshold"}};
  sc_core::sc_in<sc_dt::sc_uint<16>> command_id{{"command_id"}};
  sc_core::sc_in<bool> input_valid{{"input_valid"}};
  sc_core::sc_out<bool> input_ready{{"input_ready"}};
  sc_core::sc_in<sc_dt::sc_uint<8>> input_pixel{{"input_pixel"}};
  sc_core::sc_out<bool> point_valid{{"point_valid"}};
  sc_core::sc_in<bool> point_ready{{"point_ready"}};
  sc_core::sc_out<sc_dt::sc_uint<16>> point_x_uq10p6{{"point_x_uq10p6"}};
  sc_core::sc_out<sc_dt::sc_uint<16>> point_y_uq10p6{{"point_y_uq10p6"}};
  sc_core::sc_out<sc_dt::sc_uint<16>> point_command_id{{"point_command_id"}};
  sc_core::sc_out<bool> scan_finished{{"scan_finished"}};
  sc_core::sc_out<bool> drained{{"drained"}};
  sc_core::sc_out<sc_dt::sc_uint<64>> cycle_count{{"cycle_count"}};
  sc_core::sc_out<sc_dt::sc_uint<32>> stall_count{{"stall_count"}};

  SC_CTOR(HarrisSystemC) {{
    SC_METHOD(tick);
    sensitive << clk.pos();
    dont_initialize();
  }}

 private:
  void tick();
  void publish();
  HarrisStreamModel model_{{}};
}};

}}  // namespace harris

#endif
'''
    systemc_source = f'''// {banner.replace(chr(10), chr(10) + '// ')}
#include "harris_systemc.h"

#include <cstdint>

namespace harris {{

void HarrisSystemC::publish() {{
  input_ready.write(model_.input_ready());
  point_valid.write(model_.point_valid());
  point_x_uq10p6.write(model_.point_x());
  point_y_uq10p6.write(model_.point_y());
  point_command_id.write(model_.point_command_id());
  scan_finished.write(model_.scan_finished());
  drained.write(model_.drained());
  cycle_count.write(model_.cycles());
  stall_count.write(model_.stalls());
}}

void HarrisSystemC::tick() {{
  if (!reset_n.read()) {{
    model_.reset();
    publish();
    return;
  }}
  if (abort.read()) {{
    model_.abort();
    publish();
    return;
  }}
  if (start.read()) {{
    const bool accepted = model_.start(
        threshold.read().to_int64(),
        static_cast<std::uint16_t>(command_id.read().to_uint()));
    if (accepted) {{
      // RTL dedicates an accepted START edge to state initialization. Inputs
      // are sampled only from the following edge, regardless of input_valid.
      publish();
      return;
    }}
  }}
  model_.clock(input_valid.read(),
               static_cast<std::uint8_t>(input_pixel.read().to_uint()),
               point_ready.read());
  publish();
}}

}}  // namespace harris
'''
    outputs = {
        ROOT / "generated/include/harris_generated_metadata.h": header,
        ROOT / "generated/rtl/harris_schedule_pkg.sv": package,
        ROOT / "generated/model/harris_systemc.h": systemc_header,
        ROOT / "generated/model/harris_systemc.cpp": systemc_source,
    }
    template_root = ROOT / "tools/templates/rtl"
    for name in (
        "harris_candidate_pkg.sv",
        "harris_candidate_fifo.sv",
        "harris_subpixel_core.sv",
        "harris_scan_core.sv",
        "harris_core.sv",
        "harris_accel_dma_shell.sv",
        "harris_accel_top.sv",
    ):
        template = (template_root / name).read_text(encoding="utf-8")
        outputs[ROOT / "generated/rtl" / name] = (
            "// " + banner.replace("\n", "\n// ") + "\n" + template
        )
    # SymbiYosys resolves files relative to formal/. Keep the proved source a
    # generated mirror so freshness checking cannot silently leave it stale.
    outputs[ROOT / "formal/harris_candidate_fifo.sv"] = outputs[
        ROOT / "generated/rtl/harris_candidate_fifo.sv"
    ]
    return outputs


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    try:
        outputs = render()
        stale: list[str] = []
        for path, content in outputs.items():
            if args.check:
                if not path.exists() or path.read_text(encoding="utf-8") != content:
                    stale.append(str(path.relative_to(ROOT)))
            else:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(content, encoding="utf-8")
        if stale:
            print("stale generated files: " + ", ".join(stale), file=sys.stderr)
            return 2
    except (OSError, ValueError, KeyError, json.JSONDecodeError) as exc:
        print(f"generate: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
