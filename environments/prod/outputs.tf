output "platform" {
  description = "Names of everything the platform created."
  value = {
    buckets          = module.platform.buckets
    kms_key_alias    = module.platform.kms_key_alias
    ingest_function  = module.platform.ingest_function
    dead_letter_url  = module.platform.dead_letter_queue_url
    glue_workflow    = module.platform.glue_workflow
    glue_databases   = module.platform.glue_databases
    gold_table       = module.platform.gold_table
    athena_workgroup = module.platform.athena_workgroup
    saved_queries    = module.platform.saved_queries
    dashboard        = module.platform.dashboard
  }
}
