"""Static checks for the Glue job scripts.

PySpark is not installed locally, so the jobs cannot run here. These tests make
sure the scripts parse, accept the arguments Terraform passes them, and agree
with the Terraform definitions on column names.
"""

import ast
import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
JOBS = ROOT / "src" / "glue_jobs"
GLUE_MODULE = (ROOT / "modules" / "glue_pipeline" / "main.tf").read_text(encoding="utf-8")


def parse(name):
    return ast.parse((JOBS / name).read_text(encoding="utf-8"), filename=name)


def argparse_options(tree):
    return {
        node.args[0].value
        for node in ast.walk(tree)
        if isinstance(node, ast.Call)
        and getattr(node.func, "attr", None) == "add_argument"
        and isinstance(node.args[0], ast.Constant)
    }


def terraform_job_arguments(job):
    block = re.search(rf"{job} = \{{.*?arguments = \{{(.*?)\}}", GLUE_MODULE, re.S).group(1)
    return set(re.findall(r'"(--[a-z_-]+)"', block)) - {"--datalake-formats"}


@pytest.mark.parametrize("script", ["bronze_to_silver.py", "silver_to_gold.py"])
def test_script_parses_and_has_main_guard(script):
    tree = parse(script)
    assert any(isinstance(n, ast.FunctionDef) and n.name == "main" for n in tree.body)
    assert "__main__" in (JOBS / script).read_text(encoding="utf-8")


@pytest.mark.parametrize("job", ["bronze_to_silver", "silver_to_gold"])
def test_script_accepts_exactly_the_arguments_terraform_passes(job):
    assert argparse_options(parse(f"{job}.py")) == terraform_job_arguments(job)


def test_every_script_has_a_job_and_every_job_a_script():
    scripts = {p.stem for p in JOBS.glob("*.py")}
    jobs = set(re.findall(r"^    (\w+) = \{\n      description", GLUE_MODULE, re.M))
    assert scripts == jobs == {"bronze_to_silver", "silver_to_gold"}


def test_gold_columns_match_the_iceberg_table():
    source = (JOBS / "silver_to_gold.py").read_text(encoding="utf-8")
    produced = {"city", "month", "updated_at"} | set(re.findall(r'\.alias\("(\w+)"\)', source))
    table_block = GLUE_MODULE.split('resource "aws_glue_catalog_table" "gold"')[1].split("\n}\n")[0]
    declared = set(re.findall(r'name = "(\w+)"', table_block))
    assert produced == declared


def test_silver_columns_used_by_saved_queries_exist():
    source = (JOBS / "bronze_to_silver.py").read_text(encoding="utf-8")
    silver_columns = set(re.findall(r'\.alias\("(\w+)"\)', source)) | {"city", "observation_date"}
    queries = ROOT / "modules" / "platform" / "queries"
    for query in queries.glob("silver_*.sql"):
        sql = query.read_text(encoding="utf-8")
        used = {c for c in ("observed_at", "temperature_c", "relative_humidity_pct",
                            "precipitation_mm", "wind_speed_kmh", "observation_date") if c in sql}
        assert used <= silver_columns, query.name
