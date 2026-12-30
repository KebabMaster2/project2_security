#!/usr/bin/env python3
import argparse
from pathlib import Path
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd


def ci95(series: pd.Series) -> float:
    clean = series.dropna()
    if len(clean) < 2:
        return 0.0
    return float(1.96 * clean.std(ddof=1) / np.sqrt(len(clean)))


def fmt_val(val: float) -> str:
    if pd.isna(val):
        return "NaN"
    av = abs(val)
    if av == 0:
        return "0"
    if av < 0.1:
        return f"{val:.4f}"
    if av < 10:
        return f"{val:.2f}"
    if av < 1000:
        return f"{val:.1f}"
    return f"{val:,.0f}"


def fmt_mean_median(mean_val: float, med_val: float) -> str:
    if pd.isna(mean_val):
        return ""
    return f"{fmt_val(mean_val)}\n(med: {fmt_val(med_val)})"


def df_to_md(df: pd.DataFrame) -> str:
    try:
        return df.to_markdown(index=False)
    except Exception:
        cols = [str(c) for c in df.columns]
        lines = [
            "| " + " | ".join(cols) + " |",
            "| " + " | ".join(["---"] * len(cols)) + " |",
        ]
        for row in df.itertuples(index=False):
            lines.append("| " + " | ".join(str(v) for v in row) + " |")
        return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="Analyze Scenario A / B network measurements.")
    parser.add_argument("--input", required=True, help="Path to metrics.csv")
    parser.add_argument("--outdir", default="figures", help="Output directory for charts and tables")
    args = parser.parse_args()

    out_dir = Path(args.outdir)
    out_dir.mkdir(parents=True, exist_ok=True)

    df = pd.read_csv(args.input)
    exclude = {"scenario", "condition", "location", "repetition", "status"}
    metric_cols = [c for c in df.columns if c not in exclude]
    for col in metric_cols:
        df[col] = pd.to_numeric(df[col], errors="coerce")

    group_cols = ["condition"] + (["location"] if "location" in df.columns else [])

    rows = []
    for keys, grp in df.groupby(group_cols, sort=False):
        key_tuple = keys if isinstance(keys, tuple) else (keys,)
        base_info = dict(zip(group_cols, key_tuple))
        base_info["n_total"] = len(grp)
        base_info["n_ok"] = int((grp["status"] == "ok").sum()) if "status" in grp.columns else len(grp)
        for col in metric_cols:
            s = grp[col].dropna()
            if len(s) > 0:
                base_info[f"{col}_mean"] = round(float(s.mean()), 4)
                base_info[f"{col}_std"] = round(float(s.std(ddof=1)) if len(s) > 1 else 0.0, 4)
                base_info[f"{col}_ci95"] = round(ci95(s), 4)
                base_info[f"{col}_median"] = round(float(s.median()), 4)
                base_info[f"{col}_iqr"] = round(float(s.quantile(0.75) - s.quantile(0.25)), 4)
            else:
                for suffix in ["mean", "std", "ci95", "median", "iqr"]:
                    base_info[f"{col}_{suffix}"] = np.nan
        rows.append(base_info)

    summary_df = pd.DataFrame(rows)
    summary_df.to_csv(out_dir / "summary_stats.csv", index=False)

    key_metrics = [
        m for m in [
            "rtt_avg_ms", "icmp_loss_pct", "tcp_throughput_mbps",
            "tcp_retransmits", "udp_goodput_mbps", "udp_loss_pct",
            "udp_jitter_ms", "http_time_s"
        ] if m in metric_cols
    ]
    md_cols = group_cols + ["n_ok"] + [f"{m}_median" for m in key_metrics] + [f"{m}_mean" for m in key_metrics]
    with open(out_dir / "summary_table.md", "w", encoding="utf-8") as f:
        f.write("# Statistical Summary Table\n\n")
        f.write(df_to_md(summary_df[md_cols]))
        f.write("\n")

    df["series"] = df[group_cols].astype(str).agg(" / ".join, axis=1)
    for col in metric_cols:
        agg = (
            df.groupby("series", sort=False)[col]
            .agg(mean="mean", median="median", ci=ci95)
            .reset_index()
        )
        fig, ax = plt.subplots(figsize=(9.5, 5.2))
        x = np.arange(len(agg))
        means = agg["mean"].fillna(0.0).to_numpy()
        cis = agg["ci"].fillna(0.0).to_numpy()

        bars = ax.bar(x, means, yerr=cis, capsize=4, color="#2b5c8f", edgecolor="#16324f")

        top_vals = means + cis
        max_top = float(np.nanmax(top_vals)) if len(top_vals) > 0 else 0.0
        if max_top > 0:
            ax.set_ylim(0, max_top * 1.24)
        y_offset = max_top * 0.02 if max_top > 0 else 0.02

        for bar, raw_mean, raw_med, ci_val in zip(bars, agg["mean"], agg["median"], cis):
            if pd.isna(raw_mean):
                continue
            y_pos = float(raw_mean) + float(ci_val) + y_offset
            ax.text(
                bar.get_x() + bar.get_width() / 2.0,
                y_pos,
                fmt_mean_median(float(raw_mean), float(raw_med)),
                ha="center",
                va="bottom",
                fontsize=8.5,
                fontweight="bold",
                color="#111111",
            )

        ax.set_xticks(x)
        ax.set_xticklabels(agg["series"], rotation=25, ha="right")
        ax.set_ylabel(col)
        ax.set_title(f"{col} (Mean ± 95% CI, Median)")
        ax.grid(axis="y", linestyle="--", alpha=0.5)
        plt.tight_layout()
        plt.savefig(out_dir / f"{col}.png", dpi=150)
        plt.close(fig)

    if "location" in df.columns and set(df["location"].unique()) >= {"n3", "n6"}:
        sub = df[df["location"].isin(["n3", "n6"])]
        comp_metrics = [
            m for m in ["rtt_avg_ms", "tcp_throughput_mbps", "udp_goodput_mbps", "http_time_s"]
            if m in metric_cols
        ]
        fig, axes = plt.subplots(2, 2, figsize=(12.5, 8.5))
        for ax, m in zip(axes.flat, comp_metrics):
            piv_mean = sub.pivot_table(index="condition", columns="location", values=m, aggfunc="mean")
            piv_med = sub.pivot_table(index="condition", columns="location", values=m, aggfunc="median")
            piv_mean.plot(kind="bar", ax=ax, color=["#2b5c8f", "#d97724"], edgecolor="black")
            max_val = float(np.nanmax(piv_mean.to_numpy())) if piv_mean.size > 0 else 0.0
            if max_val > 0:
                ax.set_ylim(0, max_val * 1.24)
            for col_name, container in zip(piv_mean.columns, ax.containers):
                med_vals = piv_med[col_name].to_numpy()
                labels = [
                    fmt_mean_median(v, med)
                    for v, med in zip(container.datavalues, med_vals)
                ]
                ax.bar_label(container, labels=labels, padding=3, fontsize=7.5, fontweight="bold")
            ax.set_title(f"N3 vs N6: {m} (Mean & Median)")
            ax.set_ylabel(m)
            ax.tick_params(axis="x", rotation=20)
            ax.grid(axis="y", linestyle="--", alpha=0.5)
        plt.suptitle("Scenario B: Impairment Location Comparison (N3 gNB-UPF vs N6 UPF-DN)", fontsize=13)
        plt.tight_layout()
        plt.savefig(out_dir / "n3_vs_n6_comparison.png", dpi=150)
        plt.close(fig)

    loss_rows = df[df["condition"] == "loss_1pct"].dropna(subset=["rtt_avg_ms", "tcp_throughput_mbps"])
    if not loss_rows.empty:
        mss_bits = 1400 * 8
        c_const = 1.22
        p_loss = 0.01
        rtt_s = (loss_rows["rtt_avg_ms"].mean()) / 1000.0
        mathis_mbps = ((mss_bits / rtt_s) * (c_const / np.sqrt(p_loss))) / 1e6 if rtt_s > 0 else np.nan
        measured_mbps = loss_rows["tcp_throughput_mbps"].mean()
        with open(out_dir / "mathis_model_check.txt", "w", encoding="utf-8") as f:
            f.write(f"Condition: loss_1pct (p = {p_loss})\n")
            f.write(f"Observed Mean RTT: {rtt_s*1000:.3f} ms\n")
            f.write(f"Mathis Theoretical TCP Bound (MSS=1400B, C=1.22): {mathis_mbps:.2f} Mbps\n")
            f.write(f"Measured Mean TCP Throughput: {measured_mbps:.2f} Mbps\n")

    # Print crisp terminal summary table
    print("\n" + "=" * 88)
    print(f"  ANALYSIS SUMMARY ({args.input})")
    print("=" * 88)
    disp_cols = group_cols + [
        c for c in [
            "rtt_avg_ms_median", "tcp_throughput_mbps_median",
            "udp_goodput_mbps_median", "udp_loss_pct_median", "http_time_s_median"
        ] if c in summary_df.columns
    ]
    print(summary_df[disp_cols].to_string(index=False))
    print("=" * 88)
    print(f"[OK] Saved summary_stats.csv, summary_table.md, and {len(metric_cols)} charts -> {out_dir}\n")


if __name__ == "__main__":
    main()
