#!/usr/bin/env python3
"""Kaggle T4 x2 SFT + DPO trainer for Qwen3-0.47B JA->KO manga translation (v1 50k -> v2 200k)."""

from __future__ import annotations

import argparse
from pathlib import Path

PRESETS = {
    "v1_50k": {"epochs": 3, "lr_sft": 5e-5, "lr_dpo": 5e-6, "batch_size": 8, "grad_accum": 4},
    "v2_200k": {"epochs": 2, "lr_sft": 3e-5, "lr_dpo": 3e-6, "batch_size": 8, "grad_accum": 4},
}


def run_sft(model_name: str, train_jsonl: Path, eval_jsonl: Path | None, out_dir: Path, preset: dict) -> None:
    from datasets import load_dataset
    from transformers import AutoModelForCausalLM, AutoTokenizer
    from trl import SFTConfig, SFTTrainer

    tokenizer = AutoTokenizer.from_pretrained(model_name, trust_remote_code=True)
    if tokenizer.pad_token is None:
        tokenizer.pad_token = tokenizer.eos_token

    model = AutoModelForCausalLM.from_pretrained(model_name, trust_remote_code=True)
    data_files = {"train": str(train_jsonl)}
    if eval_jsonl and eval_jsonl.exists():
        data_files["eval"] = str(eval_jsonl)
    ds = load_dataset("json", data_files=data_files)

    cfg = SFTConfig(
        output_dir=str(out_dir),
        num_train_epochs=preset["epochs"],
        learning_rate=preset["lr_sft"],
        per_device_train_batch_size=preset["batch_size"],
        gradient_accumulation_steps=preset["grad_accum"],
        fp16=True,
        gradient_checkpointing=True,
        logging_steps=50,
        save_strategy="epoch",
        eval_strategy="epoch" if "eval" in ds else "no",
        max_length=512,
        report_to="none",
    )
    trainer = SFTTrainer(
        model=model,
        processing_class=tokenizer,
        args=cfg,
        train_dataset=ds["train"],
        eval_dataset=ds.get("eval"),
    )
    trainer.train()
    trainer.save_model(str(out_dir / "final"))
    tokenizer.save_pretrained(str(out_dir / "final"))


def run_dpo(model_path: str, dpo_jsonl: Path, out_dir: Path, preset: dict) -> None:
    from datasets import load_dataset
    from transformers import AutoModelForCausalLM, AutoTokenizer
    from trl import DPOConfig, DPOTrainer

    tokenizer = AutoTokenizer.from_pretrained(model_path, trust_remote_code=True)
    if tokenizer.pad_token is None:
        tokenizer.pad_token = tokenizer.eos_token

    model = AutoModelForCausalLM.from_pretrained(model_path, trust_remote_code=True)
    ds = load_dataset("json", data_files={"train": str(dpo_jsonl)})["train"]

    cfg = DPOConfig(
        output_dir=str(out_dir),
        num_train_epochs=1,
        learning_rate=preset["lr_dpo"],
        per_device_train_batch_size=4,
        gradient_accumulation_steps=8,
        fp16=True,
        gradient_checkpointing=True,
        beta=0.1,
        logging_steps=25,
        save_strategy="epoch",
        report_to="none",
    )
    trainer = DPOTrainer(
        model=model,
        ref_model=None,
        processing_class=tokenizer,
        args=cfg,
        train_dataset=ds,
    )
    trainer.train()
    trainer.save_model(str(out_dir / "final"))
    tokenizer.save_pretrained(str(out_dir / "final"))


def main() -> None:
    parser = argparse.ArgumentParser(description="Train Qwen3-0.47B SFT/DPO on Kaggle T4 x2")
    parser.add_argument("--stage", choices=["sft", "dpo"], required=True)
    parser.add_argument("--preset", choices=list(PRESETS.keys()), default="v1_50k")
    parser.add_argument("--model", type=str, required=True, help="HF base model ID or SFT checkpoint path")
    parser.add_argument("--train", type=Path, required=True, help="sft_train.jsonl or dpo_train.jsonl")
    parser.add_argument("--eval", type=Path, default=None, help="Optional sft_eval.jsonl")
    parser.add_argument("--out-dir", type=Path, default=Path("/kaggle/working/out"))
    args = parser.parse_args()

    preset = PRESETS[args.preset]
    if args.stage == "sft":
        run_sft(args.model, args.train, args.eval, args.out_dir, preset)
    else:
        run_dpo(args.model, args.train, args.out_dir, preset)


if __name__ == "__main__":
    main()
