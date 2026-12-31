"""Read default route roles and sample rates, omitting identifying device details."""
import json,datetime,re,subprocess
rows=json.loads(subprocess.check_output(['/usr/sbin/system_profiler','-json','SPAudioDataType']))['SPAudioDataType'][0]['_items']
roles={'time':datetime.datetime.now().astimezone().isoformat(timespec='seconds')}
for d in rows:
    name=d['_name']
    if re.fullmatch('DJI Mic Mini 2-[a-fA-F0-9]{6}',name):
        kind='DJI Mic Mini 2'
    elif name in ('MacBook Pro扬声器','MacBook Pro Speakers'):
        kind='MacBook Pro speakers'
    elif name=='Mini2 Lab Input':
        roles['virtual_hz']=d.get('coreaudio_device_srate')
        kind=name
    else:
        kind='other'
    for k in ['input','output','system']:
        if d.get('coreaudio_default_audio_'+k+'_device')=='spaudio_yes':
            roles[k]=kind
            roles[k+'_hz']=d.get('coreaudio_device_srate')
print(json.dumps(roles,indent=2))
