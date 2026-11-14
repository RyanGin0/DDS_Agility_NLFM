def config(kind='NLFM',shape='exponential',width=500):
    p=dict(kind=kind,shape=shape,start_MHz=100,stop_MHz=900,width_us=width,delay_us=0,amplitude=.7,phase_deg=20,advance_ps=0)
    if kind=='CW':p['stop_MHz']=100
    return dict(schema=3,mode='NLFM_DEMO',compensation=False,pri_us=1000,dac=dict(nyquist=[1,2]),
                nlfm=dict(shape=shape),ch=[p,dict(p,start_MHz=5600,stop_MHz=5600 if kind=='CW' else 4800,delay_us=500)])

