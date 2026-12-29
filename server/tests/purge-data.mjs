// Deterministic fixtures of an already-purged library. No loops over the
// production deletion journal and no access to an existing user database.
export function seedMarkers(t,count,offset=0){
  const stamp='2025-04-03T10:00:00.000Z'
  for(let i=offset;i<count+offset;i++){
    const id='sample-'+String(i).padStart(8,'0')+'-0000-0000-00000000'
    const tomb={id,type:'record',v:2,deleted:true,purged:true,data:{},updated:stamp,created:stamp,author:'user'}
    t.ingest(tomb)
    t.set('purge/'+id,tomb)
  }
}
