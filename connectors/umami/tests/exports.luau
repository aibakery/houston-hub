-- Exports with each access row at each of its levels. They only differ between Umami Cloud and
-- self-hosting: deployment_us.luau and deployment_eu.luau run the connector in the other regions.
return {contract=function(m)
 -- Exports per row; * marks those only self-hosted installations offer.
 local exports={
  account={read=[[profile.apiKeys.list profile.get profile.subscription profile.teams profile.twoFactor.status profile.verify
   profile.websites]],
   write=[[profile.apiKeys.create profile.apiKeys.delete profile.logout profile.sso profile.twoFactor.cancelSetup
   profile.twoFactor.confirmSetup profile.twoFactor.disable profile.twoFactor.initiateSetup
   profile.updatePassword*]]},
  administration={read=[[administration.teams administration.users.get* administration.users.list administration.users.teams*
   administration.users.twoFactor.status administration.users.websites* administration.websites]],
   write=[[administration.setTeamTwoFactorPolicy administration.setTwoFactorPolicy administration.users.create*
   administration.users.delete* administration.users.twoFactor.disable administration.users.twoFactor.setPolicy
   administration.users.update*]]},
  analytics={read=[[websites.analytics.active websites.analytics.attribution websites.analytics.breakdown
   websites.analytics.dateRange websites.analytics.expandedMetrics websites.analytics.journeys
   websites.analytics.metrics websites.analytics.pageviews websites.analytics.realtime
   websites.analytics.retention websites.analytics.stats websites.analytics.utmMetrics websites.analytics.values
   websites.eventData.arraySeries websites.eventData.dateSeries websites.eventData.events
   websites.eventData.fields websites.eventData.get websites.eventData.list websites.eventData.numericSeries
   websites.eventData.numericStats websites.eventData.pivot websites.eventData.properties
   websites.eventData.propertySeries websites.eventData.stats websites.eventData.values websites.events.list
   websites.events.series websites.events.stats websites.export websites.performance.chart
   websites.performance.metrics websites.performance.stats websites.replays.heatmaps websites.revenue.chart
   websites.revenue.metrics websites.revenue.sessions websites.revenue.stats websites.sessionData.arraySeries
   websites.sessionData.dateSeries websites.sessionData.numericSeries websites.sessionData.numericStats
   websites.sessionData.pivot websites.sessionData.properties websites.sessionData.propertySeries
   websites.sessionData.stats websites.sessionData.values websites.sessions.activity websites.sessions.get
   websites.sessions.list websites.sessions.properties websites.sessions.stats websites.sessions.weekly]],
   write=[[websites.sessions.delete]]},
  boards={read=[[boards.dashboard.get boards.get boards.list boards.shares.list]],
   write=[[boards.clone boards.create boards.dashboard.update boards.delete boards.shares.create boards.update]]},
  collection={read="",
   write=[[collection.batch collection.record collection.send]]},
  errors={read=[[websites.errors.event websites.errors.events websites.errors.issue websites.errors.issueValues
   websites.errors.list websites.errors.stats websites.errors.values]],
   write=[[websites.errors.updateIssue]]},
  links={read=[[links.charts links.get links.list links.shares.list]],
   write=[[links.create links.delete links.shares.create links.update]]},
  pixels={read=[[pixels.charts pixels.get pixels.list pixels.shares.list]],
   write=[[pixels.create pixels.delete pixels.shares.create pixels.update]]},
  replays={read=[[websites.replays.get websites.replays.isSaved websites.replays.list websites.replays.recorderConfig
   websites.replays.saved websites.sessions.replays]],
   write=[[websites.replays.save]]},
  reports={read=[[websites.annotations.get websites.annotations.list websites.funnels.get websites.funnels.list
   websites.funnels.savedStats websites.funnels.stats websites.goals.get websites.goals.list
   websites.goals.savedStats websites.goals.stats websites.segments.get websites.segments.list]],
   write=[[websites.annotations.create websites.annotations.delete websites.annotations.update websites.funnels.create
   websites.funnels.delete websites.funnels.update websites.goals.create websites.goals.delete
   websites.goals.update websites.segments.create websites.segments.delete websites.segments.update]]},
  shares={read=[[shares.bySlug shares.get websites.shares.list]],
   write=[[shares.create shares.delete shares.update websites.shares.create]]},
  system={read=[[system.heartbeat system.telemetryScript]]},
  teams={read=[[teams.boards teams.get teams.links teams.list teams.members.get teams.members.list teams.pixels teams.websites]],
   write=[[teams.create teams.delete teams.join teams.members.create teams.members.delete teams.members.update
   teams.update]]},
  websites={read=[[websites.charts websites.get websites.list]],
   write=[[websites.create websites.delete websites.reset websites.transfer websites.update]]},
 }
 local rows={"analytics","websites","reports","replays","errors","boards","links","pixels","shares","teams","account","administration","collection","system"}
 local levels={none={},read={read=true},write={read=true,write=true}}
 for deployment,host in {cloud="api.umami.is",["self-hosted"]="analytics.example.com"} do
  local cloud=deployment=="cloud"
  -- Three rotations give every row each of its levels, next to other rows at different levels.
  for rotation=0,2 do
   local access,parts={},{deployment}
   for index,row in rows do
    local choices={}
    for _,declared in m.raw.access do
     if declared.name==row then for _,level in declared.levels do table.insert(choices,level.value) end end
    end
    access[row]=choices[(index+rotation)%#choices+1]
    table.insert(parts,row.."="..access[row])
   end
   local label=table.concat(parts," ")
   local want={}
   for row,names in exports do
    local granted=levels[access[row]]
    for _,kind in {"read","write"} do
     if granted[kind] then
      for name in string.gmatch(names[kind],"%S+") do
       local selfHosted=string.sub(name,-1)=="*"
       if not (selfHosted and cloud) then table.insert(want,if selfHosted then string.sub(name,1,-2) else name) end
      end
     end
    end
   end
   local result,problem=m.exports({deployment=deployment,host=host},"token",nil,nil,access)
   assert(result and not problem,tostring(problem))
   assert(result.type=="result",label..": "..tostring(result.error))
   m.sortedEqual(want,result.exports)
  end
 end
end}
